package contract

import (
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// Agent is one version of an agent together with its current state.
type Agent struct {
	ID string `json:"id"`
	AgentConfig
	State     AgentState `json:"state"`
	Version   int        `json:"version"` // 0 until the first save
	UpdatedAt Time       `json:"updatedAt"`
	LastRunAt *Time      `json:"lastRunAt,omitempty"`
}

// AgentConfig is the part of an agent that the user decides and versions keep.
type AgentConfig struct {
	Name         string     `json:"name"`
	Task         string     `json:"task"`
	Instructions string     `json:"instructions"`
	Model        string     `json:"model,omitempty"` // empty: the default one
	Tools        List[Tool] `json:"tools"`
	Trigger      Trigger    `json:"trigger"`
	Limits       Limits     `json:"limits"`
	Memory       bool       `json:"memory"`
	Recipe       string     `json:"recipe,omitempty"` // a built-in scenario instead of the free loop
}

// AgentState is what the agent is doing now.
type AgentState string

// States of an agent.
const (
	AgentDraft   AgentState = "draft"
	AgentIdle    AgentState = "idle"
	AgentRunning AgentState = "running"
	AgentWaiting AgentState = "waitingForAnswer"
	AgentPaused  AgentState = "paused"
)

// UnmarshalText implements encoding.TextUnmarshaler.
func (s *AgentState) UnmarshalText(text []byte) error {
	return oneOf(s, text, AgentDraft, AgentIdle, AgentRunning, AgentWaiting, AgentPaused)
}

// Tool is something the agent may use, such as "jira.search".
type Tool struct {
	Name       string     `json:"name"`
	Title      string     `json:"title"`
	Permission Permission `json:"permission"`
	Service    Service    `json:"service,omitempty"` // empty: needs no connection
	Parameters Params     `json:"parameters"`
}

// Permission says whether a tool may act without the user.
type Permission string

// Permissions of a tool.
const (
	Auto   Permission = "auto"
	Ask    Permission = "ask"
	Denied Permission = "denied"
)

// UnmarshalText implements encoding.TextUnmarshaler.
func (p *Permission) UnmarshalText(text []byte) error { return oneOf(p, text, Auto, Ask, Denied) }

// Service is what the user connects with a key.
type Service string

// Services.
const (
	Jira     Service = "jira"
	Telegram Service = "telegram"
	Model    Service = "model"
)

// UnmarshalText implements encoding.TextUnmarshaler.
func (s *Service) UnmarshalText(text []byte) error { return oneOf(s, text, Jira, Telegram, Model) }

// Limits stop a run that goes on for too long or costs too much.
type Limits struct {
	MaxSteps   int   `json:"maxSteps"`
	MaxMinutes int   `json:"maxMinutes"`
	MaxCost    Money `json:"maxCost"`
}

// Trigger says what starts the agent: a schedule or, without one, the user.
type Trigger struct {
	Schedule *Schedule
}

type triggerKind string

const (
	kindChat     triggerKind = "chat"
	kindSchedule triggerKind = "schedule"
)

func (k *triggerKind) UnmarshalText(text []byte) error { return oneOf(k, text, kindChat, kindSchedule) }

type triggerJSON struct {
	Kind     triggerKind `json:"kind"`
	Schedule *Schedule   `json:"schedule,omitempty"`
}

// MarshalJSON implements json.Marshaler.
func (t Trigger) MarshalJSON() ([]byte, error) {
	if t.Schedule == nil {
		return json.Marshal(triggerJSON{Kind: kindChat})
	}
	return json.Marshal(triggerJSON{kindSchedule, t.Schedule})
}

// UnmarshalJSON implements json.Unmarshaler.
func (t *Trigger) UnmarshalJSON(data []byte) error {
	var v triggerJSON
	if err := json.Unmarshal(data, &v); err != nil {
		return err
	}
	switch {
	case v.Kind == "":
		return errors.New("trigger has no kind")
	case (v.Kind == kindSchedule) != (v.Schedule != nil):
		return fmt.Errorf("trigger of kind %q does not match its schedule", v.Kind)
	}
	t.Schedule = v.Schedule
	return nil
}

// Schedule is a set of times on chosen days of the week.
type Schedule struct {
	Times    List[TimeOfDay] `json:"times"`
	Weekdays List[Weekday]   `json:"weekdays"`
	TimeZone string          `json:"timeZone"` // a name such as "Asia/Bishkek"
}

// Weekday is numbered as in the app: 1 is Sunday, 7 is Saturday.
type Weekday int

// WeekdayOf converts from the numbering of the standard library.
func WeekdayOf(d time.Weekday) Weekday { return Weekday(d) + 1 }

// UnmarshalJSON implements json.Unmarshaler.
func (d *Weekday) UnmarshalJSON(data []byte) error {
	var n int
	if err := json.Unmarshal(data, &n); err != nil {
		return err
	}
	if n < 1 || n > 7 {
		return fmt.Errorf("weekday %d is not from 1 to 7", n)
	}
	*d = Weekday(n)
	return nil
}

// TimeOfDay is a time on the clock, "09:30" in JSON.
type TimeOfDay struct {
	Hour, Minute int
}

func (t TimeOfDay) String() string { return fmt.Sprintf("%02d:%02d", t.Hour, t.Minute) }

// MarshalText implements encoding.TextMarshaler.
func (t TimeOfDay) MarshalText() ([]byte, error) { return []byte(t.String()), nil }

// UnmarshalText implements encoding.TextUnmarshaler.
func (t *TimeOfDay) UnmarshalText(text []byte) error {
	const layout = "15:04"
	clock, err := time.Parse(layout, string(text))
	if err != nil || len(text) != len(layout) {
		return fmt.Errorf("time of day %q is not like 09:30", text)
	}
	t.Hour, t.Minute = clock.Hour(), clock.Minute()
	return nil
}

// AgentVersion is the agent as it was saved at some moment.
type AgentVersion struct {
	Number int   `json:"number"`
	Date   Time  `json:"date"`
	Agent  Agent `json:"agent"`
}
