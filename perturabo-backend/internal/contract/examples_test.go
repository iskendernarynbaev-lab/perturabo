package contract

import (
	"encoding/json"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"testing"
)

const examples = "../../testdata/contract"

// exampleTypes says what each file holds.
var exampleTypes = map[string]any{
	"agent.json":         Agent{},
	"agent-minimal.json": Agent{},
	"agent-version.json": AgentVersion{},
	"draft.json":         Draft{},
	"draft-minimal.json": Draft{},
	"problems.json":      []Problem{},
	"catalog.json":       Catalog{},
	"templates.json":     []Template{},
	"connections.json":   []Connection{},
	"statistics.json":    Statistics{},
	"overview.json":      Overview{},
	"events.json":        []Event{},
}

func read(t *testing.T, name string, to any) []byte {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(examples, name))
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(data, to); err != nil {
		t.Fatalf("%s: %v", name, err)
	}
	return data
}

func TestEveryExampleHasType(t *testing.T) {
	files, err := os.ReadDir(examples)
	if err != nil {
		t.Fatal(err)
	}
	for _, f := range files {
		if _, ok := exampleTypes[f.Name()]; !ok {
			t.Errorf("%s is not checked by any test", f.Name())
		}
	}
}

func TestExamplesSurviveRoundTrip(t *testing.T) {
	for name, kind := range exampleTypes {
		t.Run(name, func(t *testing.T) {
			value := reflect.New(reflect.TypeOf(kind)).Interface()
			var want, got any
			read(t, name, value)
			read(t, name, &want)
			data, err := json.Marshal(value)
			if err != nil {
				t.Fatal(err)
			}
			if err := json.Unmarshal(data, &got); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(got, want) {
				t.Errorf("got  %v\nwant %v", got, want)
			}
		})
	}
}

// A new field must get into the examples, or the app will not know of it.
func TestFullExamplesFillEveryField(t *testing.T) {
	var version AgentVersion
	var draft Draft
	var problems []Problem
	read(t, "agent-version.json", &version)
	read(t, "draft.json", &draft)
	read(t, "problems.json", &problems)
	var catalog Catalog
	var templates []Template
	var connections []Connection
	var statistics Statistics
	read(t, "catalog.json", &catalog)
	read(t, "templates.json", &templates)
	read(t, "connections.json", &connections)
	read(t, "statistics.json", &statistics)
	for name, v := range map[string]any{
		"catalog":    catalog,
		"template":   templates[0].Services,
		"connection": connections[0],
		"statistics": statistics,
		"day":        statistics.Week[6],
		"version":    version,
		"tool":       version.Agent.Tools[0],
		"draft":      draft,
		"guess":      draft.Guesses[0],
		"action":     *problems[len(problems)-1].Action,
	} {
		wantFilled(t, name, reflect.ValueOf(v))
	}
}

// The app has a text for every example, so every code must have one.
func TestEveryCodeHasExample(t *testing.T) {
	file, err := parser.ParseFile(token.NewFileSet(), "problem.go", nil, 0)
	if err != nil {
		t.Fatal(err)
	}
	var problems []Problem
	read(t, "problems.json", &problems)
	codes := 0
	for _, decl := range file.Decls {
		group, ok := decl.(*ast.GenDecl)
		if !ok || group.Tok != token.CONST {
			continue
		}
		for _, spec := range group.Specs {
			value, ok := spec.(*ast.ValueSpec)
			if !ok || value.Type != nil { // kinds of actions have a type, codes do not
				continue
			}
			code, err := strconv.Unquote(value.Values[0].(*ast.BasicLit).Value)
			if err != nil {
				t.Fatal(err)
			}
			codes++
			if !slices.ContainsFunc(problems, func(p Problem) bool { return p.Code == code }) {
				t.Errorf("%s has no example in problems.json", code)
			}
		}
	}
	if codes == 0 {
		t.Error("no codes found in problem.go")
	}
}

func wantFilled(t *testing.T, path string, v reflect.Value) {
	t.Helper()
	if v.Kind() == reflect.Pointer && !v.IsNil() {
		v = v.Elem()
	}
	if v.IsZero() {
		t.Errorf("%s is empty in the example", path)
	}
	// The minutes of 09:00 are zero for a good reason.
	if v.Kind() != reflect.Struct || v.Type() == reflect.TypeFor[TimeOfDay]() {
		return
	}
	for i := range v.NumField() {
		wantFilled(t, path+"."+v.Type().Field(i).Name, v.Field(i))
	}
}

func TestAgentExampleIsReadRight(t *testing.T) {
	var got Agent
	read(t, "agent.json", &got)
	lastRun := Time(1_799_118_004_125)
	want := Agent{
		ID: "5B0C2A3E-6E0B-4B43-9C39-0A4B1F6D2E11",
		AgentConfig: AgentConfig{
			Name:         "Сводка Jira",
			Task:         "Каждое утро присылай в Telegram сводку моих задач из Jira",
			Instructions: "Возьми незавершённые задачи.\nСгруппируй по статусам — и отправь 📬",
			Model:        "claude-opus-5-6",
			Tools: List[Tool]{
				{Name: "jira.search", Title: "Jira", Permission: Auto, Service: Jira, Parameters: Params{"jql": `project = "ABC" AND statusCategory != Done`}},
				{Name: "telegram.send", Title: "Telegram", Permission: Ask, Service: Telegram, Parameters: Params{"chat": "selected"}},
				{Name: "time.now", Title: "Time", Permission: Denied, Parameters: Params{}},
			},
			Trigger: Trigger{Schedule: &Schedule{
				Times: List[TimeOfDay]{{9, 0}, {18, 30}}, Weekdays: List[Weekday]{2, 3, 4, 5, 6}, TimeZone: "Asia/Bishkek",
			}},
			Limits: Limits{MaxSteps: 30, MaxMinutes: 10, MaxCost: Dollar / 2},
			Memory: true,
			Recipe: "jira_digest",
		},
		State:     AgentWaiting,
		Version:   3,
		UpdatedAt: lastRun - 24*60*60*1000 - 4125,
		LastRunAt: &lastRun,
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got  %+v\nwant %+v", got, want)
	}
}

func TestEmptyCollectionsAreNotNull(t *testing.T) {
	for _, v := range []any{Agent{}, Tool{}, Trigger{&Schedule{}}, Draft{}, Problem{}, Catalog{}, Template{}, Statistics{}, Overview{}} {
		data, err := json.Marshal(v)
		if err != nil {
			t.Fatal(err)
		}
		if strings.Contains(string(data), "null") {
			t.Errorf("%T = %s, want no null", v, data)
		}
	}
}

func TestUnknownFieldIsIgnored(t *testing.T) {
	var guess Guess
	if err := json.Unmarshal([]byte(`{"id":"1","field":"name","text":"x","later":{"a":[1]}}`), &guess); err != nil {
		t.Error(err)
	}
}
