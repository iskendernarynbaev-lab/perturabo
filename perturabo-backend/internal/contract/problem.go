package contract

// Problem is a failure the app can explain to the user. It is an error, so any
// method may return it. The wording in both languages lives in the app.
type Problem struct {
	Code   string  `json:"code"`
	Params Params  `json:"params"` // what to put into the text
	Action *Action `json:"action,omitempty"`
}

func (p *Problem) Error() string { return p.Code }

// Codes of problems.
const (
	HelloRequired    = "hello_required"
	ProtocolMismatch = "protocol_mismatch" // app, harness
	NotReady         = "not_ready"         // comes in a later version

	AgentNotFound        = "agent_not_found"
	VersionNotFound      = "version_not_found"
	DraftNotSaved        = "draft_not_saved" // the draft is not an agent yet
	NameRequired         = "name_required"
	InstructionsRequired = "instructions_required"
	LimitOutOfRange      = "limit_out_of_range" // limit, min, max
	ScheduleEmpty        = "schedule_empty"
	TimeZoneUnknown      = "time_zone_unknown" // timeZone
	ToolRepeated         = "tool_repeated"     // tool
	ToolUnknown          = "tool_unknown"      // tool
	ModelUnknown         = "model_unknown"     // model
)

// Action is what the user can do about a problem.
type Action struct {
	Kind    ActionKind `json:"kind"`
	Service Service    `json:"service,omitempty"` // for Reconnect
}

// ActionKind is the button to show.
type ActionKind string

// Kinds of actions.
const (
	Retry     ActionKind = "retry"
	Reconnect ActionKind = "reconnect"
)

// UnmarshalText implements encoding.TextUnmarshaler.
func (k *ActionKind) UnmarshalText(text []byte) error { return oneOf(k, text, Retry, Reconnect) }
