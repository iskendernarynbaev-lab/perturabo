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
)

// ErrNewer means that the database was made by a later version of the program.
var ErrNewer = errors.New("database is from a newer version")

// migrate applies the files that this database has not seen yet, in order. The
// number of the last one is kept in the database itself. A failed migration
// leaves the database as it was before that migration.
func migrate(ctx context.Context, db *sql.DB, files fs.FS, backups string, log *slog.Logger) error {
	names, err := fs.Glob(files, "*.sql") // sorted
	if err != nil {
		return fmt.Errorf("list migrations: %w", err)
	}
	for i, name := range names {
		if !strings.HasPrefix(name, fmt.Sprintf("%04d_", i+1)) {
			return fmt.Errorf("migration %s is out of order: want number %04d", name, i+1)
		}
	}

	var version int
	if err := db.QueryRowContext(ctx, "PRAGMA user_version").Scan(&version); err != nil {
		return fmt.Errorf("read database version: %w", err)
	}
	if version > len(names) {
		return fmt.Errorf("%w: it has %d, this program knows %d", ErrNewer, version, len(names))
	}
	if version == len(names) {
		return nil
	}
	if version > 0 {
		if err := backup(ctx, db, backups, version); err != nil {
			return fmt.Errorf("back up database: %w", err)
		}
	}

	for i, name := range names[version:] {
		script, err := fs.ReadFile(files, name)
		if err != nil {
			return fmt.Errorf("read migration: %w", err)
		}
		number := version + i + 1
		err = inTransaction(ctx, db, func(tx *sql.Tx) error {
			if _, err := tx.ExecContext(ctx, string(script)); err != nil {
				return err
			}
			// A PRAGMA takes no parameters.
			_, err := tx.ExecContext(ctx, fmt.Sprintf("PRAGMA user_version = %d", number))
			return err
		})
		if err != nil {
			return fmt.Errorf("migration %s: %w", name, err)
		}
		log.Info("database migrated", "migration", name)
	}
	return nil
}

// backup copies the database before it changes, one copy for each version.
func backup(ctx context.Context, db *sql.DB, dir string, version int) error {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	path := filepath.Join(dir, fmt.Sprintf("data-v%d.db", version))
	// A half-made copy must not replace a good one from an earlier attempt.
	unfinished := path + ".tmp"
	if err := os.RemoveAll(unfinished); err != nil {
		return err
	}
	if err := createPrivate(unfinished); err != nil {
		return err
	}
	if _, err := db.ExecContext(ctx, "VACUUM INTO ?", unfinished); err != nil {
		return err
	}
	return os.Rename(unfinished, path)
}
