// Command harness runs AI agents for the Perturabo macOS app.
//
// The app starts it as a child process and talks to it over stdin and stdout.
// Closing stdin is the normal way to stop it.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/api"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/logfile"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/rpc"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/secrets"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/store"
)

const (
	logSize = 5 << 20 // bytes in one log file
	oldLogs = 3
)

// Exit codes. The app has a text for each.
const (
	exitFailure = 1
	exitUsage   = 2
	exitLocked  = 3 // another harness works with the same data
	exitNewer   = 4 // the data was made by a later version
)

// version is set when building a release.
var version = "dev"

func main() {
	os.Exit(start(os.Args[1:]))
}

// start returns the exit code instead of exiting, so that deferred calls run.
func start(args []string) int {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	// Without this a write to a closed stdout kills the process on the spot.
	signal.Ignore(syscall.SIGPIPE)

	flags := flag.NewFlagSet("harness", flag.ContinueOnError)
	data := flags.String("data", "", "folder for the database and logs (default: the app's folder in Application Support)")
	switch err := flags.Parse(args); {
	case errors.Is(err, flag.ErrHelp):
		return 0
	case err != nil:
		return exitUsage
	}

	// stdout carries protocol messages only. stderr gets the reason of a failure.
	var redactor secrets.Redactor
	if err := run(ctx, *data, os.Stdin, os.Stdout, &redactor); err != nil {
		slog.New(slog.NewTextHandler(redactor.Writer(os.Stderr), nil)).Error("harness failed", "error", err)
		switch {
		case errors.Is(err, store.ErrLocked):
			return exitLocked
		case errors.Is(err, store.ErrNewer):
			return exitNewer
		}
		return exitFailure
	}
	return 0
}

// run works until the app closes in or ctx is cancelled. Both are normal stops.
func run(ctx context.Context, data string, in io.Reader, out io.Writer, redactor *secrets.Redactor) (err error) {
	if data == "" {
		if data, err = defaultData(); err != nil {
			return err
		}
	}
	// First of all: two processes must not share even the log.
	lock, err := store.Lock(data)
	if err != nil {
		return err
	}
	defer func() { err = errors.Join(err, lock.Close()) }()
	file, err := logfile.Open(filepath.Join(data, "logs", "harness.log"), logSize, oldLogs)
	if err != nil {
		return err
	}
	defer func() { err = errors.Join(err, file.Close()) }()
	log := slog.New(slog.NewTextHandler(redactor.Writer(file), nil))

	log.Info("harness started", "version", version, "pid", os.Getpid())
	// An interrupted start is a normal stop too: an unfinished migration is undone.
	if err := serve(ctx, data, in, out, log); err != nil && ctx.Err() == nil {
		log.Error("harness failed", "error", err)
		return err
	}
	log.Info("harness stopped")
	return nil
}

func serve(ctx context.Context, data string, in io.Reader, out io.Writer, log *slog.Logger) (err error) {
	db, err := store.Open(ctx, data, log)
	if err != nil {
		return err
	}
	defer func() { err = errors.Join(err, db.Close()) }()
	server := rpc.New(out, log)
	api.Register(server, version, db)
	return server.Serve(ctx, in)
}

func defaultData() (string, error) {
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", fmt.Errorf("find Application Support: %w", err)
	}
	return filepath.Join(dir, "AgentBuilder"), nil
}
