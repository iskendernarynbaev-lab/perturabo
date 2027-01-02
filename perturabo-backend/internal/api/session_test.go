package api

import (
	"bufio"
	"fmt"
	"io"
	"log/slog"
	"strings"
	"testing"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/rpc"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/store"
)

type client struct {
	t   *testing.T
	api *API
	in  io.Writer
	out *bufio.Reader

	events []string // that came before the last answer
}

func connect(t *testing.T) *client {
	t.Helper()
	log := slog.New(slog.DiscardHandler)
	db, err := store.Open(t.Context(), t.TempDir(), log)
	if err != nil {
		t.Fatal(err)
	}
	in, toServer := io.Pipe()
	fromServer, out := io.Pipe()
	s := rpc.New(out, log)
	a := Register(s, "1.2.3", db)
	done := make(chan error, 1)
	go func() { done <- s.Serve(t.Context(), in) }()
	t.Cleanup(func() {
		if err := toServer.Close(); err != nil {
			t.Error(err)
		}
		if err := <-done; err != nil {
			t.Error(err)
		}
		if err := db.Close(); err != nil {
			t.Error(err)
		}
	})
	return &client{t: t, api: a, in: toServer, out: bufio.NewReader(fromServer)}
}

// want calls a method and compares the answer without its envelope.
func (c *client) want(method, params, answer string) {
	c.t.Helper()
	if got := c.call(method, params); got != answer {
		c.t.Errorf("%s(%s) = %s, want %s", method, params, got, answer)
	}
}

func (c *client) call(method, params string) string {
	c.t.Helper()
	if _, err := fmt.Fprintf(c.in, `{"jsonrpc":"2.0","id":1,"method":%q,"params":%s}`+"\n", method, params); err != nil {
		c.t.Fatal(err)
	}
	c.events = nil
	line, err := c.out.ReadString('\n')
	for ; err == nil; line, err = c.out.ReadString('\n') {
		event, ok := strings.CutPrefix(line, `{"jsonrpc":"2.0","method":"event","params":`)
		if !ok {
			break
		}
		c.events = append(c.events, strings.TrimSuffix(event, "}\n"))
	}
	if err != nil {
		c.t.Fatal(err)
	}
	return strings.TrimSuffix(strings.TrimPrefix(line, `{"jsonrpc":"2.0","id":1,`), "}\n")
}

const (
	hello    = `{"protocol":1,"language":"ru"}`
	greeting = `"result":{"protocol":1,"version":"1.2.3"}`
	refusal  = `"error":{"code":-32000,"message":"hello_required","data":{"code":"hello_required","params":{}}}`
)

func TestHello(t *testing.T) {
	c := connect(t)
	if got := c.api.Language(); got != "en" {
		t.Errorf("Language() before hello = %q, want en", got)
	}
	c.want("settings.setLanguage", `{"language":"ru"}`, refusal)
	c.want("hello", hello, greeting)
	if got := c.api.Language(); got != "ru" {
		t.Errorf("Language() = %q, want ru", got)
	}
	c.want("settings.setLanguage", `{"language":"en"}`, `"result":null`)
	if got := c.api.Language(); got != "en" {
		t.Errorf("Language() = %q, want en", got)
	}
	c.want("hello", hello, greeting) // again is fine
}

func TestHelloRefused(t *testing.T) {
	mismatch := func(app int) string {
		return fmt.Sprintf(`"error":{"code":-32000,"message":"protocol_mismatch","data":{"code":"protocol_mismatch","params":{"app":"%d","harness":"1"}}}`, app)
	}
	badParams := func(reason string) string {
		return fmt.Sprintf(`"error":{"code":-32602,"message":"invalid params: %s"}`, reason)
	}
	for name, c := range map[string]struct{ params, answer string }{
		"newer app":        {`{"protocol":2,"language":"ru"}`, mismatch(2)},
		"no params":        {`null`, badParams("protocol is required")},
		"no protocol":      {`{"language":"ru"}`, badParams("protocol is required")},
		"no language":      {`{"protocol":1}`, badParams("language must be ru or en")},
		"unknown language": {`{"protocol":1,"language":"de"}`, badParams("language must be ru or en")},
	} {
		t.Run(name, func(t *testing.T) {
			client := connect(t)
			client.want("hello", c.params, c.answer)
			client.want("settings.setLanguage", `{"language":"ru"}`, refusal) // still closed
			client.want("hello", hello, greeting)                             // and can be retried
		})
	}
}

func TestWrongParamTypeIsReported(t *testing.T) {
	c := connect(t)
	if _, err := io.WriteString(c.in, `{"jsonrpc":"2.0","id":1,"method":"hello","params":{"protocol":"one"}}`+"\n"); err != nil {
		t.Fatal(err)
	}
	line, err := c.out.ReadString('\n')
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(line, `"code":-32602`) || !strings.Contains(line, "protocol") {
		t.Errorf("answer = %s, want invalid params that name the field", line)
	}
}

func TestBadLanguageKeepsTheOldOne(t *testing.T) {
	c := connect(t)
	c.want("hello", hello, greeting)
	c.want("settings.setLanguage", `{"language":""}`, `"error":{"code":-32602,"message":"invalid params: language must be ru or en"}`)
	if got := c.api.Language(); got != "ru" {
		t.Errorf("Language() = %q, want ru", got)
	}
}
