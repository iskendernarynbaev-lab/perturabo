package contract

import (
	"encoding/json"
	"errors"
	"math"
	"testing"
	"time"
)

func TestMoney(t *testing.T) {
	for text, want := range map[string]Money{
		"0": 0, "0.5": 500_000, "0.013": 13_000, "0.000001": 1, "100": 100 * Dollar, "12.345678": 12_345_678,
		"-0.25": -250_000, "9223372036854.775807": math.MaxInt64, "-9223372036854.775808": math.MinInt64,
	} {
		var got Money
		if err := got.UnmarshalText([]byte(text)); err != nil || got != want {
			t.Errorf("UnmarshalText(%q) = %d, %v, want %d", text, got, err, want)
		}
		if got := want.String(); got != text {
			t.Errorf("String() = %q, want %q", got, text)
		}
	}
	for text, want := range map[string]string{"0.0130": "0.013", "007.10": "7.1", "-0": "0", "5.000000": "5"} {
		var got Money
		if err := got.UnmarshalText([]byte(text)); err != nil || got.String() != want {
			t.Errorf("%q = %s, %v, want %s", text, got, err, want)
		}
	}
}

func TestMoneyIsNotRounded(t *testing.T) {
	var sum, tenth Money
	if err := tenth.UnmarshalText([]byte("0.1")); err != nil {
		t.Fatal(err)
	}
	for range 10 {
		sum += tenth
	}
	if sum != Dollar {
		t.Errorf("ten times 0.1 = %s, want 1", sum)
	}
}

func FuzzMoney(f *testing.F) {
	for _, s := range []string{"0.5", "-1.000001", "1e5", "", "."} {
		f.Add(s)
	}
	f.Fuzz(func(t *testing.T, text string) {
		var first, second Money
		if first.UnmarshalText([]byte(text)) != nil {
			return
		}
		if err := second.UnmarshalText([]byte(first.String())); err != nil || second != first {
			t.Errorf("%q = %d, then %d, %v", text, first, second, err)
		}
	})
}

func TestTime(t *testing.T) {
	const want = "2027-01-04T03:00:00.000Z"
	for _, text := range []string{want, "2027-01-04T03:00:00Z", "2027-01-04T09:00:00+06:00", "2027-01-04T03:00:00.000999Z"} {
		var got Time
		if err := got.UnmarshalText([]byte(text)); err != nil || got.String() != want {
			t.Errorf("%q = %s, %v, want %s", text, got, err, want)
		}
	}
	local := time.Date(2027, 1, 4, 9, 0, 0, 0, time.FixedZone("", 6*60*60))
	if got := TimeOf(local); got.String() != want || !got.Std().Equal(local) || got.Std().Location() != time.UTC {
		t.Errorf("TimeOf(%s) = %s", local, got)
	}
}

func TestWeekdayOf(t *testing.T) {
	if WeekdayOf(time.Sunday) != 1 || WeekdayOf(time.Monday) != 2 || WeekdayOf(time.Saturday) != 7 {
		t.Error("weekdays differ from those of the app")
	}
}

func TestChatTriggerReplacesSchedule(t *testing.T) {
	trigger := Trigger{&Schedule{TimeZone: "UTC"}}
	if err := json.Unmarshal([]byte(`{"kind":"chat"}`), &trigger); err != nil || trigger.Schedule != nil {
		t.Errorf("trigger = %+v, %v, want no schedule", trigger, err)
	}
}

func refuses[T any](t *testing.T, inputs ...string) {
	t.Helper()
	for _, in := range inputs {
		var v T
		if err := json.Unmarshal([]byte(in), &v); err == nil {
			t.Errorf("%T accepted %s as %v", v, in, v)
		}
	}
}

func TestBadValuesAreRefused(t *testing.T) {
	refuses[Money](t, `0.5`, `""`, `"."`, `".5"`, `"5."`, `"1,5"`, `"1e5"`, `"+1"`, `"--1"`, `" 1"`, `"0.0000001"`, `"٥"`, `"9223372036854.775808"`)
	refuses[Time](t, `1`, `""`, `"2027-01-04"`, `"2027-01-04T03:00:00"`, `"2027-02-30T03:00:00Z"`)
	refuses[TimeOfDay](t, `"9:00"`, `"24:00"`, `"09:60"`, `"09:00:00"`, `"-9:00"`, `900`)
	refuses[Weekday](t, `0`, `8`, `"2"`, `2.5`)
	refuses[Trigger](t, `{}`, `{"kind":"email"}`, `{"kind":"schedule"}`, `{"kind":"chat","schedule":{}}`, `[]`)
	refuses[AgentState](t, `""`, `"Idle"`, `"sleeping"`)
	refuses[Permission](t, `"always"`)
	refuses[Service](t, `"slack"`)
	refuses[Field](t, `"memory"`)
	refuses[ActionKind](t, `"call"`)
	refuses[EventKind](t, `"reset"`)
	refuses[ConnectionState](t, `"checking"`)
}

func TestProblemIsAnError(t *testing.T) {
	var err error = &Problem{Code: HelloRequired}
	if p, ok := errors.AsType[*Problem](err); !ok || p.Error() != "hello_required" {
		t.Errorf("error = %v", err)
	}
}
