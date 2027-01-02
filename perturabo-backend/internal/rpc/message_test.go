package rpc

import (
	"bufio"
	"errors"
	"io"
	"strings"
	"testing"
	"testing/iotest"
)

func TestParse(t *testing.T) {
	for name, c := range map[string]struct {
		line string
		id   string // "" means a notification
		code int    // 0 means a good request
	}{
		"number id":          {`{"jsonrpc":"2.0","id":1,"method":"a"}`, `1`, 0},
		"string id":          {`{"jsonrpc":"2.0","id":"x","method":"a","params":{}}`, `"x"`, 0},
		"notification":       {`{"jsonrpc":"2.0","method":"a"}`, ``, 0},
		"null params":        {`{"jsonrpc":"2.0","id":1,"method":"a","params":null}`, `1`, 0},
		"unknown field":      {`{"jsonrpc":"2.0","id":1,"method":"a","new":true}`, `1`, 0},
		"cut off":            {`{"jsonrpc":"2.0","id":1`, `null`, CodeParse},
		"not JSON":           {`hello`, `null`, CodeParse},
		"two in a line":      {`{} {}`, `null`, CodeParse},
		"a batch":            {`[{"jsonrpc":"2.0","id":1,"method":"a"}]`, `null`, CodeInvalidRequest},
		"wrong method type":  {`{"jsonrpc":"2.0","id":1,"method":7}`, `null`, CodeInvalidRequest},
		"null id":            {`{"jsonrpc":"2.0","id":null,"method":"a"}`, `null`, CodeInvalidRequest},
		"object id":          {`{"jsonrpc":"2.0","id":{},"method":"a"}`, `null`, CodeInvalidRequest},
		"no version":         {`{"id":1,"method":"a"}`, `1`, CodeInvalidRequest},
		"no method":          {`{"jsonrpc":"2.0","id":1}`, `1`, CodeInvalidRequest},
		"no method or id":    {`{"jsonrpc":"2.0"}`, `null`, CodeInvalidRequest},
		"params are a list":  {`{"jsonrpc":"2.0","id":1,"method":"a","params":[1]}`, `1`, CodeInvalidParams},
		"params are a value": {`{"jsonrpc":"2.0","id":1,"method":"a","params":5}`, `1`, CodeInvalidParams},
	} {
		t.Run(name, func(t *testing.T) {
			req, bad := parse([]byte(c.line))
			code := 0
			if bad != nil {
				code = bad.Code
			}
			if code != c.code || string(req.ID) != c.id {
				t.Errorf("parse() = id %q, code %d, want id %q, code %d", req.ID, code, c.id, c.code)
			}
		})
	}
}

func TestReadLine(t *testing.T) {
	const limit = 40
	full := strings.Repeat("a", limit)
	for name, c := range map[string]struct {
		in   string
		want []string // "!" stands for errTooLong
	}{
		"nothing":               {"", nil},
		"lines":                 {"a\nb\n", []string{"a", "b"}},
		"no last line end":      {"a\nb", []string{"a", "b"}},
		"empty line":            {"\na\n", []string{"", "a"}},
		"Windows line end":      {"a\r\n", []string{"a"}},
		"exactly at the limit":  {full + "\n", []string{full}},
		"at the limit, no end":  {full, []string{full}},
		"over the limit":        {full + "a\nb\n", []string{"!", "b"}},
		"far over the limit":    {strings.Repeat(full, 9) + "\nb\n", []string{"!", "b"}},
		"over the limit at end": {full + "a", []string{"!"}},
	} {
		t.Run(name, func(t *testing.T) {
			// The smallest buffer bufio allows, so that lines come in parts.
			r := bufio.NewReaderSize(strings.NewReader(c.in), 16)
			var got []string
			for {
				line, err := readLine(r, limit)
				if errors.Is(err, io.EOF) {
					break
				}
				if errors.Is(err, errTooLong) {
					line = []byte("!")
				} else if err != nil {
					t.Fatal(err)
				}
				got = append(got, string(line))
			}
			if strings.Join(got, "|") != strings.Join(c.want, "|") || len(got) != len(c.want) {
				t.Errorf("lines = %q, want %q", got, c.want)
			}
		})
	}
}

func TestReadLineReportsError(t *testing.T) {
	broken := errors.New("broken")
	in := io.MultiReader(strings.NewReader("half"), iotest.ErrReader(broken))
	if line, err := readLine(bufio.NewReader(in), 100); !errors.Is(err, broken) {
		t.Errorf("readLine() = %q, %v, want %v", line, err, broken)
	}
}
