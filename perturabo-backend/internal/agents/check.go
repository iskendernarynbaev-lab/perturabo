package agents

import (
	"cmp"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

// The app has the same limits.
const (
	maxSteps   = 200
	maxMinutes = 120
	minCost    = contract.Dollar / 100
	maxCost    = 100 * contract.Dollar
)

// check returns the settings ready to be stored, or the first problem in them.
// What means the same becomes equal: the app sends weekdays in any order.
func check(c contract.AgentConfig) (contract.AgentConfig, error) {
	c.Name = strings.TrimSpace(c.Name)
	if c.Name == "" {
		return c, &contract.Problem{Code: contract.NameRequired}
	}
	if strings.TrimSpace(c.Instructions) == "" {
		return c, &contract.Problem{Code: contract.InstructionsRequired}
	}
	if err := checkLimits(c.Limits); err != nil {
		return c, err
	}
	catalog := Catalog()
	if c.Model != "" && !slices.Contains(catalog.Models, c.Model) {
		return c, &contract.Problem{Code: contract.ModelUnknown, Params: contract.Params{"model": c.Model}}
	}
	names := map[string]bool{}
	for _, tool := range c.Tools {
		if names[tool.Name] {
			return c, &contract.Problem{Code: contract.ToolRepeated, Params: contract.Params{"tool": tool.Name}}
		}
		names[tool.Name] = true
		if !slices.ContainsFunc(catalog.Tools, func(known contract.Tool) bool { return known.Name == tool.Name }) {
			return c, &contract.Problem{Code: contract.ToolUnknown, Params: contract.Params{"tool": tool.Name}}
		}
	}
	if c.Trigger.Schedule != nil {
		schedule, err := checkSchedule(*c.Trigger.Schedule)
		if err != nil {
			return c, err
		}
		c.Trigger.Schedule = &schedule
	}
	return c, nil
}

func checkLimits(l contract.Limits) error {
	outside := func(limit, low, high string) error {
		return &contract.Problem{Code: contract.LimitOutOfRange, Params: contract.Params{"limit": limit, "min": low, "max": high}}
	}
	switch {
	case l.MaxSteps < 1 || l.MaxSteps > maxSteps:
		return outside("maxSteps", "1", strconv.Itoa(maxSteps))
	case l.MaxMinutes < 1 || l.MaxMinutes > maxMinutes:
		return outside("maxMinutes", "1", strconv.Itoa(maxMinutes))
	case l.MaxCost < minCost || l.MaxCost > maxCost:
		return outside("maxCost", minCost.String(), maxCost.String())
	}
	return nil
}

func checkSchedule(s contract.Schedule) (contract.Schedule, error) {
	if len(s.Times) == 0 || len(s.Weekdays) == 0 {
		return s, &contract.Problem{Code: contract.ScheduleEmpty}
	}
	if _, err := Zone(s.TimeZone); err != nil {
		return s, err
	}
	s.Times = slices.Clone(s.Times) // the caller keeps its own order
	slices.SortFunc(s.Times, func(a, b contract.TimeOfDay) int {
		return cmp.Or(cmp.Compare(a.Hour, b.Hour), cmp.Compare(a.Minute, b.Minute))
	})
	s.Times = slices.Compact(s.Times)
	s.Weekdays = slices.Compact(slices.Sorted(slices.Values(s.Weekdays)))
	return s, nil
}

// Zone finds a time zone by a name such as "Asia/Bishkek".
func Zone(name string) (*time.Location, error) {
	zone, err := time.LoadLocation(name)
	// The library takes these two for UTC and for the zone of this Mac.
	if err != nil || name == "" || name == "Local" {
		return nil, &contract.Problem{Code: contract.TimeZoneUnknown, Params: contract.Params{"timeZone": name}}
	}
	return zone, nil
}
