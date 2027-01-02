// Package store keeps all data in one SQLite file.
package store

import (
	"context"
	"database/sql"
	"embed"
	"errors"
	"fmt"
	"io/fs"
	"log/slog"
	"net/url"
	"os"
	"path/filepath"

	_ "modernc.org/sqlite" // the "sqlite" driver
)

//go:embed migrations/*.sql
var embedded embed.FS

const maxReaders = 4

// Store is the open database. SQLite allows one writer at a time, so writes
// take turns on a single connection while reads go on beside them.
type Store struct {
	write *sql.DB
	read  *sql.DB
}

// Open opens the database in dir, creating it or bringing it up to date first.
// The caller holds the Lock of dir.
func Open(ctx context.Context, dir string, log *slog.Logger) (*Store, error) {
	migrations, err := fs.Sub(embedded, "migrations")
	if err != nil {
		return nil, fmt.Errorf("find migrations: %w", err)
	}
	return open(ctx, dir, migrations, log)
}

func open(ctx context.Context, dir string, migrations fs.FS, log *slog.Logger) (_ *Store, err error) {
	path := filepath.Join(dir, "data.db")
	// SQLite would let other users read the file. Its helper files copy the mode.
	if err := createPrivate(path); err != nil {
		return nil, err
	}
	s := &Store{}
	defer func() {
		if err != nil {
			err = errors.Join(err, s.Close())
		}
	}()

	// FULL: a finished write survives a power cut. A message must not be sent
	// twice because the record of the first sending was lost.
	s.write, err = connect(path, 1, url.Values{
		"_txlock": {"immediate"},
		"_pragma": {"busy_timeout(5000)", "journal_mode(WAL)", "synchronous(FULL)", "fullfsync(1)", "foreign_keys(1)"},
	})
	if err != nil {
		return nil, err
	}
	if err := migrate(ctx, s.write, migrations, filepath.Join(dir, "backups"), log); err != nil {
		return nil, err
	}
	s.read, err = connect(path, maxReaders, url.Values{
		"_pragma": {"busy_timeout(5000)", "query_only(1)"},
	})
	return s, err
}

func createPrivate(path string) error {
	file, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return fmt.Errorf("create database: %w", err)
	}
	return file.Close()
}

func connect(path string, connections int, options url.Values) (*sql.DB, error) {
	// A URL, because the path may hold spaces and other special characters.
	source := url.URL{Scheme: "file", Path: path, RawQuery: options.Encode()}
	db, err := sql.Open("sqlite", source.String())
	if err != nil {
		return nil, fmt.Errorf("open database: %w", err)
	}
	db.SetMaxOpenConns(connections)
	db.SetMaxIdleConns(connections)
	return db, nil
}

// Write runs f in a transaction. Everything f did is undone if it returns an
// error, panics, or ctx ends first. f must use only tx: another Write inside
// it would wait forever.
func (s *Store) Write(ctx context.Context, f func(tx *sql.Tx) error) error {
	return inTransaction(ctx, s.write, f)
}

func inTransaction(ctx context.Context, db *sql.DB, f func(tx *sql.Tx) error) (err error) {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("begin: %w", err)
	}
	defer func() {
		// The end of ctx undoes the transaction in the background, and then
		// the error only says that it is over. The caller needs the reason.
		if errors.Is(err, sql.ErrTxDone) && ctx.Err() != nil {
			err = fmt.Errorf("%w: %w", ctx.Err(), err)
		}
	}()
	defer func() {
		// After a commit, or when ctx has ended, there is nothing left to undo.
		if undo := tx.Rollback(); undo != nil && !errors.Is(undo, sql.ErrTxDone) {
			err = errors.Join(err, fmt.Errorf("rollback: %w", undo))
		}
	}()
	if err := f(tx); err != nil {
		return err
	}
	if err := tx.Commit(); err != nil {
		return fmt.Errorf("commit: %w", err)
	}
	return nil
}

// Read returns connections that can only read.
func (s *Store) Read() *sql.DB { return s.read }

// Close waits for running queries and closes the file.
func (s *Store) Close() error {
	var errs []error
	for _, db := range []*sql.DB{s.read, s.write} {
		if db != nil {
			errs = append(errs, db.Close())
		}
	}
	return errors.Join(errs...)
}
