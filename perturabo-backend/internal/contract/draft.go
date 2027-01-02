package contract

// Draft is an agent that is not finished yet.
type Draft struct {
	Agent        Agent         `json:"agent"`
	Guesses      List[Guess]   `json:"guesses"`
	Missing      List[Service] `json:"missing"`      // the agent cannot start without these
	EditedByHand List[Field]   `json:"editedByHand"` // not to be rewritten without consent
}

// Guess is something the user did not say and the model decided.
type Guess struct {
	ID    string `json:"id"`
	Field Field  `json:"field"`
	Text  string `json:"text"`
}

// Field is a part of the agent that the user can edit.
type Field string

// Fields of an agent.
const (
	FieldName         Field = "name"
	FieldInstructions Field = "instructions"
	FieldTools        Field = "tools"
	FieldTrigger      Field = "trigger"
	FieldModel        Field = "model"
	FieldLimits       Field = "limits"
)

// UnmarshalText implements encoding.TextUnmarshaler.
func (f *Field) UnmarshalText(text []byte) error {
	return oneOf(f, text, FieldName, FieldInstructions, FieldTools, FieldTrigger, FieldModel, FieldLimits)
}
