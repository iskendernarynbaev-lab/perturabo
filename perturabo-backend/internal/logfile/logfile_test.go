package logfile

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func open(t *testing.T, path string, maxSize int64, keep int) *File {
	t.Helper()
	f, err := Open(path, maxSize, keep)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := f.Close(); err != nil {
			t.Error(err)
		}
	})
	return f
}

func write(t *testing.T, f *File, records ...string) {
	t.Helper()
	for _, r := range records {
		if n, err := f.Write([]byte(r)); err != nil || n != len(r) {
			t.Fatalf("Write(%q) = %d, %v", r, n, err)
		}
	}
}

// want checks the current file and the old ones after it; "-" means no file.
func want(t *testing.T, path string, contents ...string) {
	t.Helper()
	for i, content := range contents {
		name := path
		if i > 0 {
			name = fmt.Sprintf("%s.%d", path, i)
		}
		data, err := os.ReadFile(name)
		if errors.Is(err, fs.ErrNotExist) {
			data = []byte("-")
		} else if err != nil {
			t.Fatal(err)
		}
		if string(data) != content {
			t.Errorf("%s = %q, want %q", filepath.Base(name), data, content)
		}
	}
}

func TestRotation(t *testing.T) {
	path := filepath.Join(t.TempDir(), "a.log")
	f := open(t, path, 4, 2)
	write(t, f, "11", "22")
	want(t, path, "1122", "-") // exactly full is not over
	write(t, f, "33")
	want(t, path, "33", "1122", "-")
	write(t, f, "too long")
	want(t, path, "too long", "33", "1122")
	write(t, f, "4")
	want(t, path, "4", "too long", "33", "-")
}

func TestKeepNothing(t *testing.T) {
	path := filepath.Join(t.TempDir(), "a.log")
	f := open(t, path, 2, 0)
	write(t, f, "11", "22")
	want(t, path, "22", "-")
}

func TestReopenContinues(t *testing.T) {
	path := filepath.Join(t.TempDir(), "a.log")
	first := open(t, path, 4, 1)
	write(t, first, "11")
	if err := first.Close(); err != nil {
		t.Fatal(err)
	}
	second := open(t, path, 4, 1)
	write(t, second, "22", "33") // the old size counts
	want(t, path, "33", "1122")
}

func TestOnlyUserCanRead(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "logs")
	path := filepath.Join(dir, "a.log")
	open(t, path, 10, 1)
	for name, mode := range map[string]fs.FileMode{dir: 0o700, path: 0o600} {
		info, err := os.Stat(name)
		if err != nil {
			t.Fatal(err)
		}
		if got := info.Mode().Perm(); got != mode {
			t.Errorf("%s has mode %o, want %o", filepath.Base(name), got, mode)
		}
	}
}

func TestFailedRotationLosesNothing(t *testing.T) {
	path := filepath.Join(t.TempDir(), "a.log")
	// A folder with a file inside cannot be replaced by renaming.
	if err := os.MkdirAll(filepath.Join(path+".1", "x"), 0o700); err != nil {
		t.Fatal(err)
	}
	f := open(t, path, 2, 1)
	write(t, f, "11", "22", "33")
	want(t, path, "112233")
}

func TestOpenFails(t *testing.T) {
	dir := t.TempDir()
	if _, err := Open(dir, 10, 1); err == nil {
		t.Error("Open() accepted a folder instead of a file")
	}
	file := filepath.Join(dir, "file")
	if err := os.WriteFile(file, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := Open(filepath.Join(file, "a.log"), 10, 1); err == nil {
		t.Error("Open() accepted a file instead of a folder")
	}
}

func TestClose(t *testing.T) {
	f := open(t, filepath.Join(t.TempDir(), "a.log"), 10, 1)
	for range 2 {
		if err := f.Close(); err != nil {
			t.Errorf("Close() = %v", err)
		}
	}
	if _, err := f.Write([]byte("x")); !errors.Is(err, fs.ErrClosed) {
		t.Errorf("Write() after Close = %v, want %v", err, fs.ErrClosed)
	}
}

func TestConcurrentWrites(t *testing.T) {
	path := filepath.Join(t.TempDir(), "a.log")
	f := open(t, path, 100, 50)
	var wg sync.WaitGroup
	for range 200 {
		wg.Go(func() { write(t, f, "0123456789\n") })
	}
	wg.Wait()
	files, err := filepath.Glob(path + "*")
	if err != nil {
		t.Fatal(err)
	}
	lines := 0
	for _, name := range files {
		data, err := os.ReadFile(name)
		if err != nil {
			t.Fatal(err)
		}
		n := strings.Count(string(data), "0123456789\n")
		if n*11 != len(data) || len(data) > 100 {
			t.Errorf("%s is damaged or too long: %d bytes", filepath.Base(name), len(data))
		}
		lines += n
	}
	if lines != 200 {
		t.Errorf("%d records, want 200", lines)
	}
}
