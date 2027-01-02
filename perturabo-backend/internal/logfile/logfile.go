// Package logfile writes a log to a file of limited size.
package logfile

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sync"
)

// File starts a new file when the current one is full and keeps several old
// ones: name.1 is the newest of them. It is safe for concurrent use.
type File struct {
	path    string
	maxSize int64
	keep    int

	mu   sync.Mutex
	file *os.File
	size int64
}

// Open continues the log at path, creating it and its folder if needed.
// Only the user can read them.
func Open(path string, maxSize int64, keep int) (*File, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, fmt.Errorf("create log folder: %w", err)
	}
	f := &File{path: path, maxSize: maxSize, keep: keep}
	if err := f.open(); err != nil {
		return nil, err
	}
	return f, nil
}

func (f *File) open() error {
	file, err := os.OpenFile(f.path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return fmt.Errorf("open log: %w", err)
	}
	info, err := file.Stat()
	if err != nil {
		return errors.Join(fmt.Errorf("read log size: %w", err), file.Close())
	}
	f.file, f.size = file, info.Size()
	return nil
}

// Write adds one record. A record is never split between files, so one that is
// larger than the limit gets a file of its own.
func (f *File) Write(record []byte) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.file == nil {
		return 0, fs.ErrClosed
	}
	if f.size > 0 && f.size+int64(len(record)) > f.maxSize {
		// If that fails, the log goes on in the same file: better too long than lost.
		if err := f.rotate(); err != nil {
			f.size = 0 // try again only after another maxSize bytes
		}
	}
	n, err := f.file.Write(record)
	f.size += int64(n)
	return n, err
}

// rotate renames the files, then switches to a new one. The old file stays
// open until the new one is ready.
func (f *File) rotate() error {
	for i := f.keep; i > 0; i-- {
		from := f.path
		if i > 1 {
			from = f.old(i - 1)
		}
		if err := os.Rename(from, f.old(i)); err != nil && !errors.Is(err, fs.ErrNotExist) {
			return fmt.Errorf("rename log: %w", err)
		}
	}
	if f.keep == 0 {
		if err := os.Remove(f.path); err != nil && !errors.Is(err, fs.ErrNotExist) {
			return fmt.Errorf("remove log: %w", err)
		}
	}
	full := f.file
	if err := f.open(); err != nil {
		return err
	}
	return full.Close()
}

func (f *File) old(i int) string { return fmt.Sprintf("%s.%d", f.path, i) }

// Close ends the log. Writing after it fails.
func (f *File) Close() error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.file == nil {
		return nil
	}
	file := f.file
	f.file = nil
	return file.Close()
}
