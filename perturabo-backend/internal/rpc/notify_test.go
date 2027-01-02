package rpc

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"strings"
	"sync"
	"testing"
)

func TestNotify(t *testing.T) {
	var out, log bytes.Buffer
	s := New(&out, slog.New(slog.NewTextHandler(&log, nil)))
	s.Notify("event", map[string]string{"text": "две\nстроки"})
	if want := `{"jsonrpc":"2.0","method":"event","params":{"text":"две\nстроки"}}` + "\n"; out.String() != want {
		t.Errorf("sent %s, want %s", out.String(), want)
	}
	out.Reset()
	s.Notify("event", func() {}) // cannot be written as JSON
	if out.Len() != 0 || !strings.Contains(log.String(), "encode message") {
		t.Errorf("sent %q, log %q", out.String(), log.String())
	}
}

func TestNotificationsAndAnswersDoNotMix(t *testing.T) {
	var out bytes.Buffer
	s := New(&out, slog.New(slog.DiscardHandler))
	long := strings.Repeat("x", 10_000)
	s.Handle("echo", func(context.Context, json.RawMessage) (any, error) {
		s.Notify("event", long)
		return long, nil
	})
	var wg sync.WaitGroup
	for range 50 {
		wg.Go(func() { s.Notify("event", long) })
	}
	var in strings.Builder
	for i := range 50 {
		fmt.Fprintf(&in, `{"jsonrpc":"2.0","id":%d,"method":"echo"}`+"\n", i)
	}
	if err := s.Serve(t.Context(), strings.NewReader(in.String())); err != nil {
		t.Fatal(err)
	}
	wg.Wait()
	for line := range bytes.Lines(out.Bytes()) {
		if !json.Valid(line) {
			t.Fatalf("damaged line: %.80s", line)
		}
	}
}
