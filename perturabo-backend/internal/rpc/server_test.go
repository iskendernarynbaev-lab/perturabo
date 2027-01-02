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
	"strings"
	"sync/atomic"
	"testing"
	"testing/iotest"
	"testing/synctest"
	"time"
)

// answer is any message from the server.
type answer struct {
	Version string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Result  json.RawMessage `json:"result"`
	Error   *Error          `json:"error"`
}

// app plays the other side of the connection.
type app struct {
	t    *testing.T
	in   *io.PipeWriter
	out  *bufio.Reader
	done chan error
}

// connect starts the server and stops it when the test ends.
func connect(t *testing.T, log io.Writer, handlers map[string]Handler) *app {
	t.Helper()
	in, toServer := io.Pipe()
	fromServer, out := io.Pipe()
	s := New(out, slog.New(slog.NewTextHandler(log, nil)))
	for name, h := range handlers {
		s.Handle(name, h)
	}
	a := &app{t: t, in: toServer, out: bufio.NewReader(fromServer), done: make(chan error, 1)}
	go func() {
		err := s.Serve(t.Context(), in)
		a.done <- errors.Join(err, out.Close())
	}()
	t.Cleanup(a.close)
	return a
}

// close is a normal quit: the app closes its side and reads what is left.
func (a *app) close() {
	if err := a.in.Close(); err != nil {
		a.t.Error(err)
	}
	if _, err := io.Copy(io.Discard, a.out); err != nil {
		a.t.Error(err)
	}
	if err := <-a.done; err != nil {
		a.t.Errorf("Serve() = %v, want nil", err)
	}
	a.done <- nil // close may run again in Cleanup
}

func (a *app) send(line string) {
	a.t.Helper()
	if _, err := io.WriteString(a.in, line+"\n"); err != nil {
		a.t.Fatal(err)
	}
}

func (a *app) call(id, method, params string) {
	a.t.Helper()
	a.send(fmt.Sprintf(`{"jsonrpc":"2.0","id":%s,"method":%q,"params":%s}`, id, method, params))
}

func (a *app) cancel(id string) {
	a.t.Helper()
	a.send(fmt.Sprintf(`{"jsonrpc":"2.0","method":"cancel","params":{"id":%s}}`, id))
}

func (a *app) read() answer {
	a.t.Helper()
	line, err := a.out.ReadBytes('\n')
	if err != nil {
		a.t.Fatal(err)
	}
	var got answer
	if err := json.Unmarshal(line, &got); err != nil {
		a.t.Fatalf("%q: %v", line, err)
	}
	if got.Version != "2.0" || got.ID == nil && !bytes.Contains(line, []byte(`"id":null`)) {
		a.t.Errorf("not a JSON-RPC 2.0 answer: %s", line)
	}
	return got
}

func (a *app) wantResult(id, result string) {
	a.t.Helper()
	if got := a.read(); string(got.ID) != id || string(got.Result) != result || got.Error != nil {
		a.t.Fatalf("answer = id %s, result %s, error %v; want id %s, result %s", got.ID, got.Result, got.Error, id, result)
	}
}

func (a *app) wantError(id string, code int) answer {
	a.t.Helper()
	got := a.read()
	if string(got.ID) != id || got.Error == nil || got.Error.Code != code || got.Result != nil {
		a.t.Fatalf("answer = id %s, result %s, error %+v; want id %s, code %d", got.ID, got.Result, got.Error, id, code)
	}
	return got
}

func echo(_ context.Context, params json.RawMessage) (any, error) { return params, nil }

func untilCancelled(ctx context.Context, _ json.RawMessage) (any, error) {
	<-ctx.Done()
	return nil, ctx.Err()
}

func TestAnswers(t *testing.T) {
	a := connect(t, io.Discard, map[string]Handler{
		"echo":    echo,
		"nothing": func(context.Context, json.RawMessage) (any, error) { return nil, nil },
		"lines":   func(context.Context, json.RawMessage) (any, error) { return "one\ntwo <b>", nil },
	})
	a.call(`1`, "echo", `{"text":"привет"}`)
	a.wantResult(`1`, `{"text":"привет"}`)
	a.call(`"b-2"`, "echo", `null`)
	a.wantResult(`"b-2"`, `null`)
	a.call(`3`, "nothing", `{}`)
	a.wantResult(`3`, `null`)
	a.call(`4`, "lines", `{}`)
	if got := a.read(); string(got.Result) != `"one\ntwo \u003cb\u003e"` {
		t.Errorf("result = %s", got.Result)
	}
}

func TestNullResultIsSent(t *testing.T) {
	var out bytes.Buffer
	s := New(&out, slog.New(slog.DiscardHandler))
	s.Handle("nothing", func(context.Context, json.RawMessage) (any, error) { return nil, nil })
	if err := s.Serve(t.Context(), strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"nothing"}`)); err != nil {
		t.Fatal(err)
	}
	if want := `{"jsonrpc":"2.0","id":1,"result":null}` + "\n"; out.String() != want {
		t.Errorf("output = %q, want %q", out.String(), want)
	}
}

func TestBadMessagesDoNotStopTheServer(t *testing.T) {
	a := connect(t, io.Discard, map[string]Handler{"echo": echo})
	a.send(`{"jsonrpc":`)
	a.wantError(`null`, CodeParse)
	a.call(`1`, "missing", `{}`)
	a.wantError(`1`, CodeMethodNotFound)
	a.call(`2`, "echo", `[1]`)
	a.wantError(`2`, CodeInvalidParams)
	a.send(strings.Repeat("x", maxMessage+1))
	a.wantError(`null`, CodeInvalidRequest)
	a.send("")
	a.send("  ")
	a.call(`3`, "echo", `{}`)
	a.wantResult(`3`, `{}`)
}

func TestLongMessage(t *testing.T) {
	a := connect(t, io.Discard, map[string]Handler{"echo": echo})
	params := `{"text":"` + strings.Repeat("я", 1<<20) + `"}`
	a.call(`1`, "echo", params)
	a.wantResult(`1`, params)
}

func TestErrors(t *testing.T) {
	var log bytes.Buffer
	a := connect(t, &log, map[string]Handler{
		"visible": func(context.Context, json.RawMessage) (any, error) {
			return nil, fmt.Errorf("save: %w", &Error{Code: 7, Message: "not found", Data: map[string]string{"kind": "agent"}})
		},
		"hidden":     func(context.Context, json.RawMessage) (any, error) { return nil, errors.New("disk on fire") },
		"panic":      func(context.Context, json.RawMessage) (any, error) { panic("oops") },
		"bad result": func(context.Context, json.RawMessage) (any, error) { return func() {}, nil },
		"bad data": func(context.Context, json.RawMessage) (any, error) {
			return nil, &Error{Code: 8, Message: "odd", Data: func() {}}
		},
		"echo": echo,
	})
	a.call(`1`, "visible", `{}`)
	if e := a.wantError(`1`, 7).Error; e.Message != "not found" || fmt.Sprint(e.Data) != "map[kind:agent]" {
		t.Errorf("error = %+v", e)
	}
	a.call(`2`, "hidden", `{}`)
	if e := a.wantError(`2`, CodeInternal).Error; strings.Contains(e.Message, "fire") {
		t.Errorf("the app sees internal details: %q", e.Message)
	}
	a.call(`3`, "panic", `{}`)
	a.wantError(`3`, CodeInternal)
	a.call(`4`, "bad result", `{}`)
	a.wantError(`4`, CodeInternal)
	a.call(`5`, "bad data", `{}`)
	a.wantError(`5`, 8)
	a.call(`6`, "echo", `{}`)
	a.wantResult(`6`, `{}`)
	a.close()
	for _, want := range []string{"disk on fire", "oops", "server_test.go"} {
		if !strings.Contains(log.String(), want) {
			t.Errorf("log does not mention %q", want)
		}
	}
}

func TestBadMessageTextIsNotLogged(t *testing.T) {
	var log bytes.Buffer
	a := connect(t, &log, nil)
	a.send(`{"token":"secret-value"`)
	a.wantError(`null`, CodeParse)
	a.close()
	if strings.Contains(log.String(), "secret-value") {
		t.Errorf("log = %s", log.String())
	}
}

func TestNotificationsHaveNoAnswer(t *testing.T) {
	var calls atomic.Int32
	a := connect(t, io.Discard, map[string]Handler{
		"echo": echo,
		"woke": func(context.Context, json.RawMessage) (any, error) { calls.Add(1); return "ignored", nil },
		"bad":  func(context.Context, json.RawMessage) (any, error) { calls.Add(1); return nil, errors.New("ignored") },
	})
	a.send(`{"jsonrpc":"2.0","method":"woke"}`)
	a.send(`{"jsonrpc":"2.0","method":"bad"}`)
	a.send(`{"jsonrpc":"2.0","method":"missing"}`)
	a.call(`1`, "echo", `{}`)
	a.wantResult(`1`, `{}`)
	if rest, err := readRest(a); err != nil || len(rest) != 0 {
		t.Errorf("extra output %q, %v", rest, err)
	}
	if n := calls.Load(); n != 2 {
		t.Errorf("handlers ran %d times, want 2", n)
	}
}

func readRest(a *app) ([]byte, error) {
	if err := a.in.Close(); err != nil {
		return nil, err
	}
	return io.ReadAll(a.out)
}

func TestSlowRequestDoesNotBlockOthers(t *testing.T) {
	release := make(chan struct{})
	a := connect(t, io.Discard, map[string]Handler{
		"echo": echo,
		"slow": func(context.Context, json.RawMessage) (any, error) { <-release; return "late", nil },
	})
	a.call(`1`, "slow", `{}`)
	a.call(`2`, "echo", `{}`)
	a.wantResult(`2`, `{}`)
	close(release)
	a.wantResult(`1`, `"late"`)
}

func TestParallelAnswersStayWhole(t *testing.T) {
	const n = 200
	a := connect(t, io.Discard, map[string]Handler{"echo": echo})
	params := func(i int) string { return fmt.Sprintf(`{"n":%d,"text":%q}`, i, strings.Repeat("z", 5000)) }
	go func() {
		for i := range n {
			a.call(fmt.Sprint(i), "echo", params(i))
		}
	}()
	seen := map[string]bool{}
	for range n {
		got := a.read()
		var id int
		if err := json.Unmarshal(got.ID, &id); err != nil {
			t.Fatal(err)
		}
		if string(got.Result) != params(id) {
			t.Fatalf("answer %d is mixed up", id)
		}
		seen[string(got.ID)] = true
	}
	if len(seen) != n {
		t.Errorf("%d different answers, want %d", len(seen), n)
	}
}

func TestCancel(t *testing.T) {
	a := connect(t, io.Discard, map[string]Handler{"echo": echo, "wait": untilCancelled})
	a.call(`1`, "wait", `{}`)
	a.call(`"1"`, "wait", `{}`)
	a.cancel(`1`) // must not touch the string id "1"
	a.wantError(`1`, CodeCancelled)
	a.cancel(`1`) // already finished
	a.cancel(`99`)
	a.send(`{"jsonrpc":"2.0","method":"cancel"}`)
	a.call(`1`, "echo", `{}`) // the id is free again
	a.wantResult(`1`, `{}`)
	a.cancel(`"1"`)
	a.wantError(`"1"`, CodeCancelled)
}

func TestCancelKeepsFinishedResult(t *testing.T) {
	a := connect(t, io.Discard, map[string]Handler{
		"save": func(ctx context.Context, _ json.RawMessage) (any, error) { <-ctx.Done(); return "saved", nil },
	})
	a.call(`1`, "save", `{}`)
	a.cancel(`1`)
	a.wantResult(`1`, `"saved"`)
}

func TestBusyIDAndTooManyRequests(t *testing.T) {
	a := connect(t, io.Discard, map[string]Handler{"wait": untilCancelled})
	a.call(`0`, "wait", `{}`)
	a.call(`0`, "wait", `{}`)
	a.wantError(`0`, CodeInvalidRequest)
	for i := 1; i < maxRequests; i++ {
		a.call(fmt.Sprint(i), "wait", `{}`)
	}
	a.call(`999`, "wait", `{}`)
	a.wantError(`999`, CodeBusy)
	a.cancel(`0`)
	a.wantError(`0`, CodeCancelled)
}

func TestStopCancelsRunningRequests(t *testing.T) {
	for name, stop := range map[string]func(context.CancelFunc, io.Closer) error{
		"input closed":      func(_ context.CancelFunc, in io.Closer) error { return in.Close() },
		"context cancelled": func(cancel context.CancelFunc, _ io.Closer) error { cancel(); return nil },
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				ctx, cancel := context.WithCancel(t.Context())
				in, app := io.Pipe()
				var out bytes.Buffer
				s := New(&out, slog.New(slog.DiscardHandler))
				s.Handle("wait", untilCancelled)
				done := make(chan error, 1)
				go func() { done <- s.Serve(ctx, in) }()
				if _, err := io.WriteString(app, `{"jsonrpc":"2.0","id":1,"method":"wait"}`+"\n"); err != nil {
					t.Fatal(err)
				}
				synctest.Wait()
				started := time.Now()
				if err := stop(cancel, app); err != nil {
					t.Fatal(err)
				}
				if err := <-done; err != nil || time.Since(started) != 0 {
					t.Errorf("Serve() = %v after %v, want nil at once", err, time.Since(started))
				}
				if !strings.Contains(out.String(), "-32800") {
					t.Errorf("output = %q, want a cancelled answer", out.String())
				}
				if err := app.Close(); err != nil { // lets the blocked read end
					t.Error(err)
				}
			})
		})
	}
}

func TestStuckRequestDoesNotHoldTheExit(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		release := make(chan struct{})
		s := New(io.Discard, slog.New(slog.DiscardHandler))
		s.Handle("stuck", func(context.Context, json.RawMessage) (any, error) { <-release; return nil, nil })
		started := time.Now()
		if err := s.Serve(t.Context(), strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"stuck"}`)); err != nil {
			t.Errorf("Serve() = %v, want nil", err)
		}
		if took := time.Since(started); took != stopTimeout {
			t.Errorf("stopped after %v, want %v", took, stopTimeout)
		}
		close(release)
	})
}

type brokenWriter struct{ err error }

func (w brokenWriter) Write([]byte) (int, error) { return 0, w.err }

func TestServeReportsBrokenStreams(t *testing.T) {
	broken := errors.New("broken")
	log := slog.New(slog.DiscardHandler)
	if err := New(io.Discard, log).Serve(t.Context(), iotest.ErrReader(broken)); !errors.Is(err, broken) {
		t.Errorf("broken input: Serve() = %v", err)
	}

	in, app := io.Pipe()
	t.Cleanup(func() {
		if err := app.Close(); err != nil {
			t.Error(err)
		}
	})
	done := make(chan error, 1)
	go func() { done <- New(brokenWriter{broken}, log).Serve(t.Context(), in) }()
	if _, err := io.WriteString(app, "{\n"); err != nil {
		t.Fatal(err)
	}
	if err := <-done; !errors.Is(err, broken) {
		t.Errorf("broken output: Serve() = %v", err)
	}
}

func TestHandleRejectsTakenNames(t *testing.T) {
	for _, name := range []string{"echo", cancelMethod} {
		t.Run(name, func(t *testing.T) {
			s := New(io.Discard, slog.New(slog.DiscardHandler))
			s.Handle("echo", echo)
			defer func() {
				if recover() == nil {
					t.Error("Handle() accepted a taken name")
				}
			}()
			s.Handle(name, echo)
		})
	}
}

// Whatever the input, the server survives and writes only whole JSON lines.
func FuzzServe(f *testing.F) {
	for _, seed := range []string{
		`{"jsonrpc":"2.0","id":1,"method":"echo","params":{"a":1}}`,
		`{"jsonrpc":"2.0","method":"cancel","params":{"id":1}}`,
		`{"jsonrpc":"2.0","id":"1","method":"cancel","params":{"id":[]}}`,
		"[]\nnull\n{}\n\xff\n\"", `{"id":1e999,"ID":2}`,
	} {
		f.Add([]byte(seed))
	}
	f.Fuzz(func(t *testing.T, in []byte) {
		var out bytes.Buffer
		s := New(&out, slog.New(slog.DiscardHandler))
		s.Handle("echo", echo)
		if err := s.Serve(t.Context(), bytes.NewReader(in)); err != nil {
			t.Fatal(err)
		}
		for line := range bytes.Lines(out.Bytes()) {
			if !json.Valid(line) || line[len(line)-1] != '\n' {
				t.Errorf("bad output line %q", line)
			}
		}
	})
}
