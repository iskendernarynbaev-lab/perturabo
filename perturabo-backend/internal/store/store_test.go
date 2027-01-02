package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"io/fs"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"testing/fstest"
)

var quiet = slog.New(slog.DiscardHandler)

// scripts are migrations numbered from 1.
func scripts(list ...string) fs.FS {
	files := fstest.MapFS{}
	for i, s := range list {
		files[fmt.Sprintf("%04d_test.sql", i+1)] = &fstest.MapFile{Data: []byte(s)}
	}
	return files
}

const (
	createNotes = `CREATE TABLE notes (text TEXT NOT NULL) STRICT; INSERT INTO notes VALUES ('first');`
	addSecond   = `INSERT INTO notes VALUES ('second');`
)

// openWith opens dir and closes it when the test ends. Closing twice is fine.
func openWith(t *testing.T, dir string, migrations fs.FS) *Store {
	t.Helper()
	s, err := open(t.Context(), dir, migrations, quiet)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { closeStore(t, s) })
	return s
}

func closeStore(t *testing.T, s *Store) {
	t.Helper()
	if err := s.Close(); err != nil {
		t.Error(err)
	}
}

func text(t *testing.T, db *sql.DB, query string) string {
	t.Helper()
	var got string
	if err := db.QueryRowContext(t.Context(), query).Scan(&got); err != nil {
		t.Fatalf("%s: %v", query, err)
	}
	return got
}

func wantNotes(t *testing.T, s *Store, want string) {
	t.Helper()
	if got := text(t, s.Read(), "SELECT coalesce(group_concat(text), '') FROM notes"); got != want {
		t.Errorf("notes = %q, want %q", got, want)
	}
}

func TestRealMigrations(t *testing.T) {
	dir := t.TempDir()
	for range 2 { // a new database, then the same one again
		s, err := Open(t.Context(), dir, quiet)
		if err != nil {
			t.Fatal(err)
		}
		if got := text(t, s.Read(), "SELECT group_concat(name) FROM (SELECT name FROM sqlite_schema WHERE type = 'table' ORDER BY name)"); got != "agent_versions,agents,drafts" {
			t.Errorf("tables = %s", got)
		}
		if got := text(t, s.Read(), "PRAGMA integrity_check"); got != "ok" {
			t.Errorf("integrity_check = %s", got)
		}
		closeStore(t, s)
	}
	if _, err := os.Stat(filepath.Join(dir, "backups")); !errors.Is(err, fs.ErrNotExist) {
		t.Errorf("backups were made without a need: %v", err)
	}
}

func TestSettings(t *testing.T) {
	s := openWith(t, t.TempDir(), scripts())
	for pragma, want := range map[string]string{
		"journal_mode": "wal", "synchronous": "2", "fullfsync": "1", "foreign_keys": "1", "busy_timeout": "5000",
	} {
		if got := text(t, s.write, "PRAGMA "+pragma); got != want {
			t.Errorf("%s = %s, want %s", pragma, got, want)
		}
	}
}

func TestFolderWithSpecialCharacters(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "Папка ? # % 100%25 & d")
	if err := os.Mkdir(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	openWith(t, dir, scripts(createNotes))
	info, err := os.Stat(filepath.Join(dir, "data.db-wal"))
	if err != nil {
		t.Fatalf("the database is somewhere else: %v", err)
	}
	if got := info.Mode().Perm(); got != 0o600 {
		t.Errorf("mode = %o, want 600", got)
	}
}

func TestMigrationsRunOnce(t *testing.T) {
	dir := t.TempDir()
	s := openWith(t, dir, scripts(createNotes))
	wantNotes(t, s, "first")
	closeStore(t, s)
	s = openWith(t, dir, scripts(createNotes, addSecond))
	wantNotes(t, s, "first,second")
	closeStore(t, s)
	s = openWith(t, dir, scripts(createNotes, addSecond))
	wantNotes(t, s, "first,second")
}

func TestBackupBeforeMigration(t *testing.T) {
	dir := t.TempDir()
	closeStore(t, openWith(t, dir, scripts(createNotes)))
	// A leftover of an interrupted attempt must not get in the way.
	backups := filepath.Join(dir, "backups")
	if err := os.Mkdir(backups, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(backups, "data-v1.db.tmp"), []byte("half"), 0o600); err != nil {
		t.Fatal(err)
	}
	closeStore(t, openWith(t, dir, scripts(createNotes, addSecond)))

	entries, err := os.ReadDir(backups)
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || entries[0].Name() != "data-v1.db" {
		t.Fatalf("backups = %v, want only data-v1.db", entries)
	}
	info, err := entries[0].Info()
	if err != nil {
		t.Fatal(err)
	}
	if got := info.Mode().Perm(); got != 0o600 {
		t.Errorf("mode = %o, want 600", got)
	}

	// The copy works as a database of its own.
	restored := t.TempDir()
	if err := os.Rename(filepath.Join(backups, "data-v1.db"), filepath.Join(restored, "data.db")); err != nil {
		t.Fatal(err)
	}
	wantNotes(t, openWith(t, restored, scripts(createNotes)), "first")
}

func TestFailedMigrationChangesNothing(t *testing.T) {
	dir := t.TempDir()
	closeStore(t, openWith(t, dir, scripts(createNotes)))

	bad := scripts(createNotes, addSecond, `DELETE FROM notes; INSERT INTO missing VALUES (1);`)
	for range 2 { // a second attempt fails in the same way
		_, err := open(t.Context(), dir, bad, quiet)
		if err == nil || !strings.Contains(err.Error(), "0003_test.sql") {
			t.Fatalf("open() = %v, want an error that names the migration", err)
		}
	}
	// The good migration before it stays, the bad one leaves no trace.
	s := openWith(t, dir, scripts(createNotes, addSecond))
	wantNotes(t, s, "first,second")
	closeStore(t, s)
	wantNotes(t, openWith(t, dir, scripts(createNotes, addSecond, `DELETE FROM notes`)), "")
}

func TestFailedBackupStopsMigration(t *testing.T) {
	dir := t.TempDir()
	closeStore(t, openWith(t, dir, scripts(createNotes)))
	if err := os.WriteFile(filepath.Join(dir, "backups"), nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := open(t.Context(), dir, scripts(createNotes, addSecond), quiet); err == nil || !strings.Contains(err.Error(), "back up") {
		t.Errorf("open() = %v, want a backup error", err)
	}
	wantNotes(t, openWith(t, dir, scripts(createNotes)), "first")
}

func TestOpenRefuses(t *testing.T) {
	t.Run("newer database", func(t *testing.T) {
		dir := t.TempDir()
		closeStore(t, openWith(t, dir, scripts(createNotes, addSecond)))
		if _, err := open(t.Context(), dir, scripts(createNotes), quiet); !errors.Is(err, ErrNewer) {
			t.Errorf("open() = %v, want %v", err, ErrNewer)
		}
		wantNotes(t, openWith(t, dir, scripts(createNotes, addSecond)), "first,second")
	})
	t.Run("not a database", func(t *testing.T) {
		dir := t.TempDir()
		path := filepath.Join(dir, "data.db")
		content := strings.Repeat("something else ", 100)
		if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := open(t.Context(), dir, scripts(createNotes), quiet); err == nil {
			t.Error("open() accepted a file that is not a database")
		}
		if data, err := os.ReadFile(path); err != nil || string(data) != content {
			t.Errorf("the file was changed, %v", err)
		}
	})
	t.Run("gap in numbers", func(t *testing.T) {
		files := fstest.MapFS{"0001_a.sql": {}, "0003_b.sql": {}}
		if _, err := open(t.Context(), t.TempDir(), files, quiet); err == nil || !strings.Contains(err.Error(), "0003_b.sql") {
			t.Errorf("open() = %v, want an error that names the file", err)
		}
	})
	t.Run("no folder", func(t *testing.T) {
		if _, err := open(t.Context(), filepath.Join(t.TempDir(), "missing"), scripts(), quiet); !errors.Is(err, fs.ErrNotExist) {
			t.Errorf("open() = %v, want %v", err, fs.ErrNotExist)
		}
	})
	t.Run("cancelled", func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		cancel()
		if _, err := open(ctx, t.TempDir(), scripts(createNotes), quiet); !errors.Is(err, context.Canceled) {
			t.Errorf("open() = %v, want %v", err, context.Canceled)
		}
	})
}

func add(ctx context.Context, note string) func(*sql.Tx) error {
	return func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx, "INSERT INTO notes VALUES (?)", note)
		return err
	}
}

func TestWrite(t *testing.T) {
	s := openWith(t, t.TempDir(), scripts(createNotes))
	if err := s.Write(t.Context(), add(t.Context(), "kept")); err != nil {
		t.Fatal(err)
	}
	failure := errors.New("failure")
	if err := s.Write(t.Context(), func(tx *sql.Tx) error {
		return errors.Join(add(t.Context(), "undone")(tx), failure)
	}); !errors.Is(err, failure) {
		t.Errorf("Write() = %v, want %v", err, failure)
	}
	ctx, cancel := context.WithCancel(t.Context())
	if err := s.Write(ctx, func(tx *sql.Tx) error {
		defer cancel()
		return add(ctx, "cancelled")(tx)
	}); !errors.Is(err, context.Canceled) {
		t.Errorf("Write() = %v, want %v", err, context.Canceled)
	}
	// database/sql may undo the transaction on its own before the commit.
	undone, cancelUndone := context.WithCancel(t.Context())
	if err := s.Write(undone, func(tx *sql.Tx) error {
		if err := add(undone, "cancelled early")(tx); err != nil {
			return err
		}
		cancelUndone()
		for {
			if _, err := tx.ExecContext(t.Context(), "SELECT 1"); errors.Is(err, sql.ErrTxDone) {
				return nil
			}
		}
	}); !errors.Is(err, context.Canceled) {
		t.Errorf("Write() = %v, want %v", err, context.Canceled)
	}
	if err := s.Write(ctx, func(*sql.Tx) error { return nil }); !errors.Is(err, context.Canceled) {
		t.Errorf("Write() = %v, want %v", err, context.Canceled)
	}
	func() {
		defer func() {
			if recover() == nil {
				t.Error("panic was swallowed")
			}
		}()
		err := s.Write(t.Context(), func(tx *sql.Tx) error {
			if err := add(t.Context(), "panicked")(tx); err != nil {
				return err
			}
			panic("oops")
		})
		t.Errorf("Write() = %v, want a panic", err)
	}()
	// The only writing connection is free again.
	if err := s.Write(t.Context(), add(t.Context(), "last")); err != nil {
		t.Fatal(err)
	}
	wantNotes(t, s, "first,kept,last")
}

func TestReadCannotWrite(t *testing.T) {
	s := openWith(t, t.TempDir(), scripts(createNotes))
	if _, err := s.Read().ExecContext(t.Context(), "DELETE FROM notes"); err == nil {
		t.Error("Read() allowed a write")
	}
	wantNotes(t, s, "first")
}

func TestReadDuringWrite(t *testing.T) {
	s := openWith(t, t.TempDir(), scripts(createNotes))
	err := s.Write(t.Context(), func(tx *sql.Tx) error {
		if err := add(t.Context(), "new")(tx); err != nil {
			return err
		}
		wantNotes(t, s, "first") // not blocked, and sees only finished writes
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	wantNotes(t, s, "first,new")
}

func TestConcurrentWrites(t *testing.T) {
	s := openWith(t, t.TempDir(), scripts(`CREATE TABLE counter (n INTEGER) STRICT; INSERT INTO counter VALUES (0);`))
	var wg sync.WaitGroup
	for range 40 {
		wg.Go(func() {
			// Reading first and writing after loses updates if writers overlap.
			err := s.Write(t.Context(), func(tx *sql.Tx) error {
				var n int
				if err := tx.QueryRowContext(t.Context(), "SELECT n FROM counter").Scan(&n); err != nil {
					return err
				}
				_, err := tx.ExecContext(t.Context(), "UPDATE counter SET n = ?", n+1)
				return err
			})
			if err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if got := text(t, s.Read(), "SELECT n FROM counter"); got != "40" {
		t.Errorf("counter = %s, want 40", got)
	}
}

func TestLock(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "new", "folder")
	lock, err := Lock(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := Lock(dir); !errors.Is(err, ErrLocked) {
		t.Errorf("second Lock() = %v, want %v", err, ErrLocked)
	}
	if err := lock.Close(); err != nil {
		t.Fatal(err)
	}
	lock, err = Lock(dir)
	if err != nil {
		t.Fatalf("Lock() after Close = %v", err)
	}
	if err := lock.Close(); err != nil {
		t.Error(err)
	}
	if info, err := os.Stat(dir); err != nil || info.Mode().Perm() != 0o700 {
		t.Errorf("folder = %v, %v, want mode 700", info, err)
	}
}

func TestLockFails(t *testing.T) {
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "harness.lock"), 0o700); err != nil {
		t.Fatal(err)
	}
	if _, err := Lock(dir); err == nil || errors.Is(err, ErrLocked) {
		t.Errorf("Lock() = %v, want an error other than %v", err, ErrLocked)
	}
}
