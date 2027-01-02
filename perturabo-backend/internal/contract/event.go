package contract

// Event tells the app that something has changed, whoever changed it.
type Event struct {
	Kind  EventKind `json:"kind"`
	Agent *Agent    `json:"agent,omitempty"` // for AgentChanged
	ID    string    `json:"id,omitempty"`    // for AgentDeleted
}

// EventKind says what has changed.
type EventKind string

// Kinds of events. An agent is changed when it is created, too.
const (
	AgentChanged EventKind = "agentChanged"
	AgentDeleted EventKind = "agentDeleted"
)

// UnmarshalText implements encoding.TextUnmarshaler.
func (k *EventKind) UnmarshalText(text []byte) error {
	return oneOf(k, text, AgentChanged, AgentDeleted)
}
