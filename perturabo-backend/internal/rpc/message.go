package rpc

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"io"
)

// Error codes. All but the last two are defined by JSON-RPC 2.0.
const (
	CodeParse          = -32700
	CodeInvalidRequest = -32600
	CodeMethodNotFound = -32601
	CodeInvalidParams  = -32602
	CodeInternal       = -32603
	CodeCancelled      = -32800
	CodeBusy           = -32001
)

// Error is a failure the app is allowed to see. Handlers return it on purpose;
// any other error reaches the app as CodeInternal without details.
type Error struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    any    `json:"data,omitempty"`
}

func (e *Error) Error() string { return e.Message }

type request struct {
	Version string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"` // nil in a notification
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params"`
}

type success struct {
	Version string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Result  json.RawMessage `json:"result"`
}

type notification struct {
	Version string `json:"jsonrpc"`
	Method  string `json:"method"`
	Params  any    `json:"params"`
}

type failure struct {
	Version string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"` // null when the request had no readable id
	Error   *Error          `json:"error"`
}

var null = json.RawMessage("null")

// parse reads one message. On failure the request still carries the id if it was readable.
func parse(line []byte) (request, *Error) {
	if !json.Valid(line) {
		return request{ID: null}, &Error{Code: CodeParse, Message: "invalid JSON"}
	}
	var r request
	if err := json.Unmarshal(line, &r); err != nil {
		return request{ID: null}, &Error{Code: CodeInvalidRequest, Message: "not a request"}
	}
	if r.ID != nil && !isID(r.ID) {
		return request{ID: null}, &Error{Code: CodeInvalidRequest, Message: "id must be a string or a number"}
	}
	if r.Version != "2.0" || r.Method == "" {
		if r.ID == nil {
			r.ID = null
		}
		return r, &Error{Code: CodeInvalidRequest, Message: "not a JSON-RPC 2.0 request"}
	}
	if bytes.Equal(r.Params, null) {
		r.Params = nil
	}
	if r.Params != nil && r.Params[0] != '{' {
		return r, &Error{Code: CodeInvalidParams, Message: "params must be an object"}
	}
	return r, nil
}

func isID(raw json.RawMessage) bool {
	return len(raw) > 0 && (raw[0] == '"' || raw[0] == '-' || '0' <= raw[0] && raw[0] <= '9')
}

var errTooLong = errors.New("message is too long")

// readLine returns the next line without its end. A line over the limit is
// skipped whole and reported as errTooLong, so reading can go on after it.
// The last line may have no line end; io.EOF comes with the call after it.
func readLine(r *bufio.Reader, limit int) ([]byte, error) {
	var line []byte
	tooLong := false
	for {
		part, err := r.ReadSlice('\n')
		if !tooLong && len(line)+len(bytes.TrimRight(part, "\r\n")) > limit {
			tooLong, line = true, nil
		}
		if !tooLong {
			line = append(line, part...)
		}
		switch {
		case errors.Is(err, bufio.ErrBufferFull):
			continue
		case err != nil && !errors.Is(err, io.EOF):
			return nil, err
		case tooLong:
			return nil, errTooLong
		case err != nil && len(line) == 0:
			return nil, io.EOF
		}
		return bytes.TrimRight(line, "\r\n"), nil
	}
}
