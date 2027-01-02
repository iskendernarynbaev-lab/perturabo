// Package secrets keeps keys and tokens out of the log.
package secrets

import (
	"cmp"
	"io"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
)

const (
	hidden = "[hidden]"
	// Hiding shorter values would spoil ordinary words. Real keys are longer.
	minLength = 8
)

// patterns catch keys that nobody registered, such as one in an error text.
var patterns = []*regexp.Regexp{
	regexp.MustCompile(`sk-[A-Za-z0-9_-]{16,}`),              // model providers
	regexp.MustCompile(`[0-9]{6,}(:|%3A)[A-Za-z0-9_-]{30,}`), // Telegram bots, also inside a URL
	regexp.MustCompile(`ATATT[A-Za-z0-9_=-]{16,}`),           // Atlassian
	regexp.MustCompile(`(?i)\b(Basic|Bearer) +[A-Za-z0-9._~+/=-]{8,}`),
}

// Redactor replaces secrets with a mark. It is safe for concurrent use.
type Redactor struct {
	mu    sync.RWMutex
	known []string // longest first, so that a part never hides before the whole
	swap  *strings.Replacer
}

// Add hides value from now on, in every form it can take in a log line.
// Values shorter than 8 bytes are ignored.
func (r *Redactor) Add(value string) {
	if len(value) < minLength {
		return
	}
	quoted := strconv.Quote(value)
	r.mu.Lock()
	defer r.mu.Unlock()
	r.known = append(r.known, value, quoted[1:len(quoted)-1], url.QueryEscape(value), url.PathEscape(value))
	slices.SortFunc(r.known, func(a, b string) int {
		return cmp.Or(cmp.Compare(len(b), len(a)), cmp.Compare(a, b))
	})
	r.known = slices.Compact(r.known)
	pairs := make([]string, 0, 2*len(r.known))
	for _, k := range r.known {
		pairs = append(pairs, k, hidden)
	}
	r.swap = strings.NewReplacer(pairs...)
}

// Clean returns text without secrets.
func (r *Redactor) Clean(text string) string {
	r.mu.RLock()
	swap := r.swap
	r.mu.RUnlock()
	if swap != nil {
		text = swap.Replace(text)
	}
	for _, p := range patterns {
		text = p.ReplaceAllString(text, hidden)
	}
	return text
}

// Writer cleans everything on its way to w. Each Write must hold a whole
// record, as slog does: a secret split between two writes is not noticed.
func (r *Redactor) Writer(w io.Writer) io.Writer { return writer{r, w} }

type writer struct {
	r *Redactor
	w io.Writer
}

func (w writer) Write(p []byte) (int, error) {
	if _, err := io.WriteString(w.w, w.r.Clean(string(p))); err != nil {
		return 0, err
	}
	return len(p), nil
}
