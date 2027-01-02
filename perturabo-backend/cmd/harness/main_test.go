package main

import (
	"bufio"
	"bytes"
	"context"
	"database/sql"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"testing/iotest"
	"time"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/secrets"
)

const (
	// asHarness makes the test binary behave as the real program.
	asHarness = "PERTURABO_TEST_RUN_MAIN"
	deadline  = 10 * time.Second

	hello    = `{"jsonrpc":"2.0","id":1,"method":"hello","params":{"protocol":1,"language":"ru"}}` + "\n"
	greeting = `{"jsonrpc":"2.0","id":1,"result":{"protocol":1,"version":"dev"}}` + "\n"
)

func TestMain(m *testing.M) {
	if os.Getenv(asHarness) != "" {
		main()
		return
	}
	os.Exit(m.Run())
}

func TestRunWritesLog(t *testing.T) {
	data := t.TempDir()
	var out bytes.Buffer
	if err := run(t.Context(), data, strings.NewReader(hello), &out, &secrets.Redactor{}); err != nil {
		t.Fatal(err)
	}
	if out.String() != greeting {
		t.Errorf("output = %q, want %q", out.String(), greeting)
	}
	log := readLog(t, data)
	for _, want := range []string{"harness started", "version=dev", "harness stopped"} {
		if !strings.Contains(log, want) {
			t.Errorf("log does not mention %q: %s", want, log)
		}
	}
}

func TestAgentsOutliveHarness(t *testing.T) {
	data := t.TempDir()
	// Input stays open until the last answer: closing it cancels what is still running.
	session := func(request string) string {
		in, app := io.Pipe()
		answers, out := io.Pipe()
		done := make(chan error, 1)
		go func() { done <- run(t.Context(), data, in, out, &secrets.Redactor{}) }()
		lines := bufio.NewReader(answers)
		var answer string
		for _, message := range []string{hello, request + "\n"} {
			if _, err := io.WriteString(app, message); err != nil {
				t.Fatal(err)
			}
			for {
				line, err := lines.ReadString('\n')
				if err != nil {
					t.Fatal(err)
				}
				if answer = line; !strings.Contains(line, `"method":"event"`) {
					break
				}
			}
		}
		closeFile(t, app)
		if err := <-done; err != nil {
			t.Fatal(err)
		}
		return answer
	}
	saved := session(`{"jsonrpc":"2.0","id":2,"method":"agents.save","params":{"agent":{"id":"one","name":"Сводка","instructions":"Собери",` +
		`"trigger":{"kind":"chat"},"limits":{"maxSteps":30,"maxMinutes":10,"maxCost":"0.5"}}}}`)
	if !strings.Contains(saved, `"version":1`) {
		t.Errorf("saved = %s", saved)
	}
	if got := session(`{"jsonrpc":"2.0","id":2,"method":"agents.get","params":{"id":"one"}}`); got != saved {
		t.Errorf("after a restart %s, want %s", got, saved)
	}
}

func TestRunHidesSecretsInLog(t *testing.T) {
	const secret = "very-secret-value"
	data := t.TempDir()
	var redactor secrets.Redactor
	redactor.Add(secret)
	// The name of an unknown method is logged as it came.
	in := strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"` + secret + `"}`)
	if err := run(t.Context(), data, in, io.Discard, &redactor); err != nil {
		t.Fatal(err)
	}
	log := readLog(t, data)
	if strings.Contains(log, secret) || !strings.Contains(log, "[hidden]") {
		t.Errorf("log = %s", log)
	}
}

func TestRunStopsOnCancelWithInputOpen(t *testing.T) {
	in, app := io.Pipe()
	t.Cleanup(func() { closeFile(t, app) })
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if err := run(ctx, t.TempDir(), in, io.Discard, &secrets.Redactor{}); err != nil {
		t.Errorf("run() = %v, want nil", err)
	}
}

func TestRunReportsReadError(t *testing.T) {
	broken := errors.New("broken pipe")
	data := t.TempDir()
	if err := run(t.Context(), data, iotest.ErrReader(broken), io.Discard, &secrets.Redactor{}); !errors.Is(err, broken) {
		t.Errorf("run() = %v, want %v", err, broken)
	}
	if log := readLog(t, data); !strings.Contains(log, "broken pipe") {
		t.Errorf("log does not hold the reason: %s", log)
	}
}

func TestDefaultData(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	if err := run(t.Context(), "", strings.NewReader(""), io.Discard, &secrets.Redactor{}); err != nil {
		t.Fatal(err)
	}
	readLog(t, filepath.Join(home, "Library", "Application Support", "AgentBuilder"))

	t.Setenv("HOME", "")
	if err := run(t.Context(), "", strings.NewReader(""), io.Discard, &secrets.Redactor{}); err == nil {
		t.Error("run() worked without a home folder")
	}
}

func TestProcessExitsCleanly(t *testing.T) {
	for name, stop := range map[string]func(*os.Process, io.Closer) error{
		"input closed": func(_ *os.Process, in io.Closer) error { return in.Close() },
		"SIGTERM":      func(p *os.Process, _ io.Closer) error { return p.Signal(syscall.SIGTERM) },
		"SIGINT":       func(p *os.Process, _ io.Closer) error { return p.Signal(os.Interrupt) },
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			cmd := harness(t)
			var stderr bytes.Buffer
			cmd.Stderr = &stderr
			stdin, err := cmd.StdinPipe()
			if err != nil {
				t.Fatal(err)
			}
			stdout, err := cmd.StdoutPipe()
			if err != nil {
				t.Fatal(err)
			}
			if err := cmd.Start(); err != nil {
				t.Fatal(err)
			}

			// An answer means that signals are already handled.
			if _, err := io.WriteString(stdin, hello); err != nil {
				t.Fatal(err)
			}
			out := bufio.NewReader(stdout)
			if line, err := out.ReadString('\n'); err != nil || line != greeting {
				t.Fatalf("answer = %q, %v, want %q", line, err, greeting)
			}
			if err := stop(cmd.Process, stdin); err != nil {
				t.Fatal(err)
			}
			rest, err := io.ReadAll(out)
			if err != nil {
				t.Fatal(err)
			}
			if err := cmd.Wait(); err != nil {
				t.Errorf("exit: %v, want code 0", err)
			}
			// stdout is for protocol messages, stderr for failures.
			if len(rest) != 0 || stderr.Len() != 0 {
				t.Errorf("extra output: stdout %q, stderr %q", rest, stderr.String())
			}
		})
	}
}

func TestProcessReportsFailure(t *testing.T) {
	t.Parallel()
	// Reading a directory fails, unlike reading a closed pipe.
	dir, err := os.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { closeFile(t, dir) })
	cmd := harness(t)
	cmd.Stdin = dir
	wantFailure(t, cmd, exitFailure, "read input")
}

func TestProcessReportsBadDataFolder(t *testing.T) {
	t.Parallel()
	file := filepath.Join(t.TempDir(), "file")
	if err := os.WriteFile(file, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	wantFailure(t, harness(t, "-data", file), exitFailure, "create data folder")
}

func TestProcessReportsNewerData(t *testing.T) {
	t.Parallel()
	data := t.TempDir()
	db, err := sql.Open("sqlite", filepath.Join(data, "data.db"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.ExecContext(t.Context(), "PRAGMA user_version = 999"); err != nil {
		t.Fatal(err)
	}
	closeFile(t, db)
	wantFailure(t, harness(t, "-data", data), exitNewer, "newer version")
}

func TestProcessKeepsDataToItself(t *testing.T) {
	t.Parallel()
	data := t.TempDir()
	first := harness(t, "-data", data)
	stdin, err := first.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	stdout, err := first.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := first.Start(); err != nil {
		t.Fatal(err)
	}
	if _, err := io.WriteString(stdin, hello); err != nil {
		t.Fatal(err)
	}
	if line, err := bufio.NewReader(stdout).ReadString('\n'); err != nil || line != greeting {
		t.Fatalf("answer = %q, %v, want %q", line, err, greeting)
	}

	wantFailure(t, harness(t, "-data", data), exitLocked, "another harness")

	// Even a killed harness does not leave the data locked.
	if err := first.Process.Kill(); err != nil {
		t.Fatal(err)
	}
	if err := first.Wait(); err == nil {
		t.Error("killed harness exited with code 0")
	}
	if err := harness(t, "-data", data).Run(); err != nil {
		t.Errorf("after the first one: %v, want code 0", err)
	}
}

func TestProcessArguments(t *testing.T) {
	t.Parallel()
	wantFailure(t, harness(t, "-unknown"), exitUsage, "-unknown")
	if err := harness(t, "-help").Run(); err != nil {
		t.Errorf("-help: %v, want code 0", err)
	}
}

// The app may die without closing stdin first. The harness must end by itself
// with an error, not be killed by SIGPIPE.
func TestProcessNoticesClosedOutput(t *testing.T) {
	t.Parallel()
	cmd := harness(t)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	stdin, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	closeFile(t, stdout)
	// One message may not be enough: a process that another test starts at this
	// moment briefly holds a copy of the pipe. Write until the harness is gone.
	for err == nil {
		_, err = io.WriteString(stdin, "{\n")
		time.Sleep(time.Millisecond)
	}
	checkFailure(t, cmd.Wait(), exitFailure, stderr.String(), "write output")
}

// harness prepares the real program, not started yet, with a folder of its own.
func harness(t *testing.T, args ...string) *exec.Cmd {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), deadline)
	t.Cleanup(cancel)
	// A repeated flag replaces the earlier one, so a test can set its own folder.
	cmd := exec.CommandContext(ctx, os.Args[0], append([]string{"-data", t.TempDir()}, args...)...)
	// Without the second variable the race detector adds a second to every exit.
	cmd.Env = append(os.Environ(), asHarness+"=1", "GORACE=atexit_sleep_ms=0",
		"GOCOVERDIR="+t.TempDir()) // processes must not share it
	return cmd
}

func wantFailure(t *testing.T, cmd *exec.Cmd, code int, reason string) {
	t.Helper()
	var stdout, stderr bytes.Buffer
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	checkFailure(t, cmd.Run(), code, stderr.String(), reason)
	if stdout.Len() != 0 {
		t.Errorf("stdout = %q, want nothing", stdout.String())
	}
}

func checkFailure(t *testing.T, err error, code int, stderr, reason string) {
	t.Helper()
	if exit, ok := errors.AsType[*exec.ExitError](err); !ok || exit.ExitCode() != code {
		t.Errorf("exit: %v, want code %d", err, code)
	}
	if !strings.Contains(stderr, reason) {
		t.Errorf("stderr = %q, want it to mention %q", stderr, reason)
	}
}

func readLog(t *testing.T, data string) string {
	t.Helper()
	log, err := os.ReadFile(filepath.Join(data, "logs", "harness.log"))
	if err != nil {
		t.Fatal(err)
	}
	return string(log)
}

func closeFile(t *testing.T, c io.Closer) {
	t.Helper()
	if err := c.Close(); err != nil {
		t.Error(err)
	}
}
