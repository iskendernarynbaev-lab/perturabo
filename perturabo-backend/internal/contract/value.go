// Package contract holds the data that the app and the harness exchange.
//
// The app has the same types in Swift. Examples of their JSON live in
// testdata/contract and are meant for the tests of both sides.
//
// Decoding checks only the form: known names, readable numbers and dates.
// Absent optional fields are left out, and collections are never null.
package contract

import (
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// Money is an amount in millionths of a US dollar. In JSON it is a string such
// as "0.013", because a number there could lose its last digits.
type Money int64

// Dollar is one US dollar.
const Dollar Money = 1_000_000

const moneyDigits = 6

func (m Money) String() string {
	sign, size := "", uint64(m)
	if m < 0 {
		sign, size = "-", -size
	}
	text := fmt.Sprintf("%s%d.%0*d", sign, size/uint64(Dollar), moneyDigits, size%uint64(Dollar))
	return strings.TrimSuffix(strings.TrimRight(text, "0"), ".")
}

// MarshalText implements encoding.TextMarshaler.
func (m Money) MarshalText() ([]byte, error) { return []byte(m.String()), nil }

// UnmarshalText reads a plain decimal. It refuses an amount that it would have to round.
func (m *Money) UnmarshalText(text []byte) error {
	number, negative := strings.CutPrefix(string(text), "-")
	whole, fraction, point := strings.Cut(number, ".")
	if !isDigits(whole) || point && !isDigits(fraction) || len(fraction) > moneyDigits {
		return fmt.Errorf("amount %q is not a decimal with up to %d digits after the point", text, moneyDigits)
	}
	digits := whole + fraction + strings.Repeat("0", moneyDigits-len(fraction))
	if negative {
		digits = "-" + digits
	}
	n, err := strconv.ParseInt(digits, 10, 64)
	if err != nil {
		return fmt.Errorf("amount %q is too large", text)
	}
	*m = Money(n)
	return nil
}

func isDigits(s string) bool { return s != "" && strings.Trim(s, "0123456789") == "" }

// Time is a moment in milliseconds since 1970, as the database keeps it. In
// JSON it is always UTC with three digits: "2027-01-04T03:00:00.000Z".
type Time int64

const timeLayout = "2006-01-02T15:04:05.000Z"

// TimeOf drops everything smaller than a millisecond.
func TimeOf(t time.Time) Time { return Time(t.UnixMilli()) }

// Std converts to the type of the standard library, in UTC.
func (t Time) Std() time.Time { return time.UnixMilli(int64(t)).UTC() }

func (t Time) String() string { return t.Std().Format(timeLayout) }

// MarshalText implements encoding.TextMarshaler.
func (t Time) MarshalText() ([]byte, error) { return []byte(t.String()), nil }

// UnmarshalText accepts any RFC 3339 time, whatever its offset.
func (t *Time) UnmarshalText(text []byte) error {
	moment, err := time.Parse(time.RFC3339, string(text))
	if err != nil {
		return fmt.Errorf("time %q is not in RFC 3339", text)
	}
	*t = TimeOf(moment)
	return nil
}

// List is a slice that is written as [] when empty, never as null.
type List[T any] []T

// MarshalJSON implements json.Marshaler.
func (l List[T]) MarshalJSON() ([]byte, error) {
	if l == nil {
		return []byte("[]"), nil
	}
	return json.Marshal([]T(l))
}

// Params are named strings, written as {} when empty, never as null.
type Params map[string]string

// MarshalJSON implements json.Marshaler.
func (p Params) MarshalJSON() ([]byte, error) {
	if p == nil {
		return []byte("{}"), nil
	}
	return json.Marshal(map[string]string(p))
}

var errUnknown = errors.New("unknown value")

// oneOf reads a name that must be in the list.
func oneOf[T ~string](to *T, text []byte, known ...T) error {
	for _, k := range known {
		if string(k) == string(text) {
			*to = k
			return nil
		}
	}
	return fmt.Errorf("%w %q, want one of %q", errUnknown, text, known)
}
