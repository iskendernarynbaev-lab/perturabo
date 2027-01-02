package contract

// Catalog is what an agent can be made of.
type Catalog struct {
	Tools  List[Tool]   `json:"tools"`
	Models List[string] `json:"models"` // the first one is the default
}

// Template is a ready idea of an agent.
type Template struct {
	ID       string        `json:"id"`
	Title    string        `json:"title"`
	Summary  string        `json:"summary"`
	Services List[Service] `json:"services"`
	Blank    *Agent        `json:"blank,omitempty"` // absent: coming later
}

// Connection is the state of one service. It never holds the key.
type Connection struct {
	ID             string          `json:"id"`
	Service        Service         `json:"service"`
	Name           string          `json:"name"`
	State          ConnectionState `json:"state"`
	TokenExpiresAt *Time           `json:"tokenExpiresAt,omitempty"`
	Account        string          `json:"account,omitempty"` // an e-mail in Jira or the name of a bot
}

// ConnectionState says whether the service can be used.
type ConnectionState string

// States of a connection. The app also has "checking", which is its own.
const (
	NotConnected  ConnectionState = "notConnected"
	Connected     ConnectionState = "connected"
	NeedsNewToken ConnectionState = "needsNewToken"
)

// UnmarshalText implements encoding.TextUnmarshaler.
func (s *ConnectionState) UnmarshalText(text []byte) error {
	return oneOf(s, text, NotConnected, Connected, NeedsNewToken)
}

// Statistics is the numbers on the home screen.
type Statistics struct {
	Created   int       `json:"created"`
	Running   int       `json:"running"`
	RunsToday int       `json:"runsToday"`
	Waiting   int       `json:"waiting"`
	Week      List[Day] `json:"week"` // seven days, today is the last
}

// Day is the number of runs in one day.
type Day struct {
	Date Time `json:"date"` // its first moment in the time zone of the user
	Runs int  `json:"runs"`
}

// Overview is what the menu bar shows.
type Overview struct {
	Running    int            `json:"running"`
	Waiting    List[struct{}] `json:"waiting"`    // approvals, empty until agents can run
	RecentRuns List[struct{}] `json:"recentRuns"` // runs, empty until agents can run
	CanPause   bool           `json:"canPause"`
}
