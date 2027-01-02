// Package rpc exchanges JSON-RPC 2.0 messages with the app, one per line.
//
// Requests run at the same time and may be answered in any order. The app
// stops a request with the notification {"method":"cancel","params":{"id":...}}.
// The server may send notifications of its own at any moment.
package rpc

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"runtime/debug"
	"sync"
	"time"
)

const (
	maxMessage  = 16 << 20 // bytes in one line
	maxRequests = 256      // running at the same time
	stopTimeout = 5 * time.Second

	cancelMethod = "cancel"
)

// Handler serves one method. params is a JSON object, or nil if none were sent.
// ctx ends when the app cancels the request or the harness stops.
type Handler func(ctx context.Context, params json.RawMessage) (any, error)

// Server answers requests from one app.
type Server struct {
	log      *slog.Logger
	handlers map[string]Handler

	writing sync.Mutex // keeps lines whole
	out     io.Writer
	broken  chan error // first failed write

	mu      sync.Mutex
	running map[string]context.CancelFunc // by request id
	work    sync.WaitGroup
}

// New returns a server that writes its answers to out.
func New(out io.Writer, log *slog.Logger) *Server {
	return &Server{
		log:      log,
		handlers: map[string]Handler{},
		out:      out,
		broken:   make(chan error, 1),
		running:  map[string]context.CancelFunc{},
	}
}

// Handle registers a method. Call it before Serve.
// It panics on a name that is already taken: that is a mistake in the code.
func (s *Server) Handle(method string, h Handler) {
	if _, taken := s.handlers[method]; taken || method == cancelMethod {
		panic("rpc: method registered twice: " + method)
	}
	s.handlers[method] = h
}

// Serve handles messages until in ends or ctx is cancelled; both return nil.
// Before returning it cancels running requests and gives them time to finish.
// Call it once.
func (s *Server) Serve(ctx context.Context, in io.Reader) error {
	ctx, cancel := context.WithCancel(ctx)
	defer s.finish()
	defer cancel()

	type input struct {
		line []byte
		err  error
	}
	inputs := make(chan input)
	// A blocked read cannot be cancelled: then this goroutine ends with the process.
	go func() {
		r := bufio.NewReader(in)
		for {
			line, err := readLine(r, maxMessage)
			select {
			case inputs <- input{line, err}:
			case <-ctx.Done():
				return
			}
			if err != nil && !errors.Is(err, errTooLong) {
				return
			}
		}
	}()

	for {
		select {
		case <-ctx.Done():
			return nil
		case err := <-s.broken:
			return fmt.Errorf("write output: %w", err)
		case next := <-inputs:
			switch {
			case errors.Is(next.err, io.EOF):
				return nil
			case errors.Is(next.err, errTooLong):
				s.fail(null, &Error{Code: CodeInvalidRequest, Message: errTooLong.Error()})
			case next.err != nil:
				return fmt.Errorf("read input: %w", next.err)
			case len(bytes.TrimSpace(next.line)) > 0:
				s.receive(ctx, next.line)
			}
		}
	}
}

// finish waits for running requests, but not forever: one may be stuck.
func (s *Server) finish() {
	done := make(chan struct{})
	go func() {
		s.work.Wait()
		close(done)
	}()
	timer := time.NewTimer(stopTimeout)
	defer timer.Stop()
	select {
	case <-done:
	case <-timer.C:
		s.log.Warn("requests did not stop in time")
	}
}

func (s *Server) receive(ctx context.Context, line []byte) {
	req, bad := parse(line)
	if bad != nil {
		// The text is not logged: it may hold a key.
		s.log.Warn("bad message", "reason", bad.Message)
		if req.ID != nil {
			s.fail(req.ID, bad)
		}
		return
	}
	if req.Method == cancelMethod {
		s.cancel(req)
		return
	}
	h, ok := s.handlers[req.Method]
	if !ok {
		s.log.Warn("unknown method", "method", req.Method)
		if req.ID != nil {
			s.fail(req.ID, &Error{Code: CodeMethodNotFound, Message: "unknown method"})
		}
		return
	}
	s.start(ctx, req, h)
}

func (s *Server) start(ctx context.Context, req request, h Handler) {
	if req.ID == nil {
		s.work.Go(func() {
			if _, err := s.call(ctx, req, h); err != nil {
				s.log.Error("notification failed", "method", req.Method, "error", err)
			}
		})
		return
	}

	id := string(req.ID)
	ctx, cancel := context.WithCancel(ctx)
	s.mu.Lock()
	_, taken := s.running[id]
	busy := len(s.running) >= maxRequests
	if !taken && !busy {
		s.running[id] = cancel
	}
	s.mu.Unlock()
	if taken || busy {
		cancel()
		if taken {
			s.fail(req.ID, &Error{Code: CodeInvalidRequest, Message: "id is already in use"})
		} else {
			s.fail(req.ID, &Error{Code: CodeBusy, Message: "too many requests"})
		}
		return
	}

	s.work.Go(func() {
		defer cancel()
		result, err := s.call(ctx, req, h)
		cancelled := ctx.Err() != nil
		// Forget the id before answering: after the answer the app may reuse it.
		s.mu.Lock()
		delete(s.running, id)
		s.mu.Unlock()
		s.answer(req, result, err, cancelled)
	})
}

// call runs the handler and encodes its result. A panic becomes an error, so
// one faulty method does not take all agents down.
func (s *Server) call(ctx context.Context, req request, h Handler) (result json.RawMessage, err error) {
	defer func() {
		if p := recover(); p != nil {
			s.log.Error("panic in handler", "method", req.Method, "panic", p, "stack", string(debug.Stack()))
			result, err = nil, errors.New("panic in handler")
		}
	}()
	value, err := h(ctx, req.Params)
	if err != nil {
		return nil, err
	}
	data, err := json.Marshal(value)
	if err != nil {
		return nil, fmt.Errorf("encode result: %w", err)
	}
	return data, nil
}

func (s *Server) answer(req request, result json.RawMessage, err error, cancelled bool) {
	if err == nil {
		s.write(success{Version: "2.0", ID: req.ID, Result: result})
		return
	}
	if cancelled {
		s.fail(req.ID, &Error{Code: CodeCancelled, Message: "cancelled"})
		return
	}
	if visible, ok := errors.AsType[*Error](err); ok {
		s.fail(req.ID, visible)
		return
	}
	s.log.Error("request failed", "method", req.Method, "error", err)
	s.fail(req.ID, &Error{Code: CodeInternal, Message: "internal error"})
}

// cancel stops a running request, which then answers CodeCancelled. An unknown
// id is normal: the request may have finished a moment ago.
func (s *Server) cancel(req request) {
	var params struct {
		ID json.RawMessage `json:"id"`
	}
	if req.Params != nil {
		if err := json.Unmarshal(req.Params, &params); err != nil {
			s.log.Warn("bad cancel", "error", err)
		}
	}
	s.mu.Lock()
	stop := s.running[string(params.ID)]
	s.mu.Unlock()
	if stop != nil {
		stop()
	}
	if req.ID != nil {
		s.write(success{Version: "2.0", ID: req.ID, Result: null})
	}
}

// Notify sends the app a message that needs no answer.
func (s *Server) Notify(method string, params any) {
	s.write(notification{Version: "2.0", Method: method, Params: params})
}

func (s *Server) fail(id json.RawMessage, e *Error) {
	s.write(failure{Version: "2.0", ID: id, Error: e})
}

func (s *Server) write(message any) {
	line, err := json.Marshal(message)
	if err != nil {
		// Only Error.Data can fail to encode, and the app still needs an answer.
		f, ok := message.(failure)
		if !ok || f.Error.Data == nil {
			s.log.Error("encode message", "error", err)
			return
		}
		s.log.Error("encode error data", "error", err)
		s.fail(f.ID, &Error{Code: f.Error.Code, Message: f.Error.Message})
		return
	}
	s.writing.Lock()
	defer s.writing.Unlock()
	if _, err := s.out.Write(append(line, '\n')); err != nil {
		select {
		case s.broken <- err:
		default: // the first failure is enough
		}
	}
}
