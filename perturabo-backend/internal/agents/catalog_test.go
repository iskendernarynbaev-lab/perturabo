package agents

import (
	"encoding/json"
	"os"
	"reflect"
	"strings"
	"testing"
	"unicode"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

func readExample(t *testing.T, name string, to any) {
	t.Helper()
	data, err := os.ReadFile("../../testdata/contract/" + name)
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(data, to); err != nil {
		t.Fatal(err)
	}
}

// The app is tested on the examples, so they must be what the harness really says.
func TestExamplesAreUpToDate(t *testing.T) {
	var catalog contract.Catalog
	readExample(t, "catalog.json", &catalog)
	if got := Catalog(); !reflect.DeepEqual(got, catalog) {
		t.Errorf("catalog = %+v\nexample   %+v", got, catalog)
	}
	var templates contract.List[contract.Template]
	readExample(t, "templates.json", &templates)
	got, err := Templates("en", "Asia/Bishkek", start)
	if err != nil || !reflect.DeepEqual(got, templates) {
		t.Errorf("templates = %+v, %v\nexample     %+v", got, err, templates)
	}
}

func TestTemplatesSpeakBothLanguages(t *testing.T) {
	isCyrillic := func(r rune) bool { return unicode.Is(unicode.Cyrillic, r) }
	for _, language := range []string{"ru", "en"} {
		list, err := Templates(language, "UTC", start)
		if err != nil {
			t.Fatal(err)
		}
		for _, template := range list {
			texts := []string{template.Title, template.Summary}
			if template.Blank != nil {
				texts = append(texts, template.Blank.Name, template.Blank.Task, template.Blank.Instructions)
			}
			for _, text := range texts {
				if text == "" || strings.ContainsFunc(text, isCyrillic) != (language == "ru") {
					t.Errorf("%s in %s: %q", template.ID, language, text)
				}
			}
		}
	}
}

func TestTemplateCanBeSaved(t *testing.T) {
	a := open(t, t.TempDir())
	list, err := Templates("ru", "Asia/Bishkek", start)
	if err != nil {
		t.Fatal(err)
	}
	ready := 0
	for _, template := range list {
		if template.Blank != nil {
			ready++
			if saved := save(t, a, *template.Blank); saved.Recipe != digestRecipe {
				t.Errorf("recipe = %q", saved.Recipe)
			}
		}
	}
	if ready != 1 {
		t.Errorf("%d templates are ready, want 1", ready)
	}
	_, err = Templates("ru", "Mars/Base", start)
	wantProblem(t, err, contract.TimeZoneUnknown)
}

func TestCatalogIsNotShared(t *testing.T) {
	Catalog().Tools[0].Parameters["jql"] = "changed"
	if got := Catalog().Tools[0].Parameters["jql"]; got != openIssues {
		t.Errorf("jql = %q: one caller changed it for all", got)
	}
}
