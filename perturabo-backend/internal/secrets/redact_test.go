package secrets

import (
	"bytes"
	"errors"
	"log/slog"
	"net/url"
	"strings"
	"sync"
	"testing"
)

func TestKnownSecrets(t *testing.T) {
	const odd = `p"a\s/s w+rd` // changes when quoted or put into a URL
	var r Redactor
	for _, s := range []string{"longsecret", "longsecret-with-tail", odd, "short"} {
		r.Add(s)
	}
	r.Add("longsecret") // twice is fine
	for name, c := range map[string]struct{ in, want string }{
		"plain":            {"key longsecret end", "key [hidden] end"},
		"several":          {"longsecret longsecret", "[hidden] [hidden]"},
		"one inside other": {"longsecret-with-tail", "[hidden]"},
		"as is":            {odd, "[hidden]"},
		"in a URL query":   {"?t=" + url.QueryEscape(odd), "?t=[hidden]"},
		"in a URL path":    {"/" + url.PathEscape(odd), "/[hidden]"},
		"short is ignored": {"short", "short"},
		"nothing to hide":  {"Сводка готова", "Сводка готова"},
	} {
		t.Run(name, func(t *testing.T) {
			if got := r.Clean(c.in); got != c.want {
				t.Errorf("Clean(%q) = %q, want %q", c.in, got, c.want)
			}
		})
	}
}

func TestUnknownSecrets(t *testing.T) {
	tail := strings.Repeat("aB3_", 9)
	var r Redactor
	for name, c := range map[string]struct{ in, want string }{
		"model key":       {"key=sk-ant-api03-" + tail, "key=[hidden]"},
		"Telegram URL":    {"https://api.telegram.org/bot1234567:" + tail + "/getMe", "https://api.telegram.org/bot[hidden]/getMe"},
		"Telegram token":  {"token 1234567:" + tail, "token [hidden]"},
		"Atlassian token": {"ATATT3x" + tail + "=1A", "[hidden]"},
		"Basic header":    {"Authorization: Basic dXNlcjp0b2tlbg==", "Authorization: [hidden]"},
		"Bearer header":   {"authorization: bearer abcdefgh123", "authorization: [hidden]"},
		"time and words":  {"19:02:20 basic setup, 1234567: done", "19:02:20 basic setup, 1234567: done"},
	} {
		t.Run(name, func(t *testing.T) {
			if got := r.Clean(c.in); got != c.want {
				t.Errorf("Clean(%q) = %q, want %q", c.in, got, c.want)
			}
		})
	}
}

func TestWriterCleansLog(t *testing.T) {
	const secret = `my "quoted" secret`
	var r Redactor
	var out bytes.Buffer
	log := slog.New(slog.NewTextHandler(r.Writer(&out), nil))
	r.Add(secret) // added after the log was made
	log.Info("message "+secret, "value", secret, "error", errors.New("bad "+secret))
	if got := out.String(); strings.Contains(got, "quoted") || strings.Count(got, hidden) != 3 {
		t.Errorf("log = %s", got)
	}
}

type brokenWriter struct{}

var errBroken = errors.New("broken")

func (brokenWriter) Write([]byte) (int, error) { return 0, errBroken }

func TestWriterReportsOriginalLengthAndErrors(t *testing.T) {
	var r Redactor
	r.Add("longsecret")
	var out bytes.Buffer
	if n, err := r.Writer(&out).Write([]byte("longsecret")); n != 10 || err != nil {
		t.Errorf("Write() = %d, %v, want 10, nil", n, err)
	}
	if n, err := r.Writer(brokenWriter{}).Write([]byte("x")); n != 0 || !errors.Is(err, errBroken) {
		t.Errorf("Write() = %d, %v, want 0, %v", n, err, errBroken)
	}
}

func TestConcurrentUse(t *testing.T) {
	var r Redactor
	var wg sync.WaitGroup
	for i := range 20 {
		secret := strings.Repeat(string(rune('a'+i)), 12)
		wg.Go(func() {
			r.Add(secret)
			if got := r.Clean(secret); got != hidden {
				t.Errorf("Clean() = %q right after Add", got)
			}
		})
	}
	wg.Wait()
}
