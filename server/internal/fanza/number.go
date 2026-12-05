package fanza

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

var numberPattern = regexp.MustCompile(`^(\d{0,3}[A-Z]{2,6})-(\d{3,5})$`)

// Number is a product code such as SSIS-001.
type Number struct {
	Prefix string
	Value  int
	digits string
}

func ParseNumber(s string) (Number, bool) {
	m := numberPattern.FindStringSubmatch(strings.ToUpper(s))
	if m == nil {
		return Number{}, false
	}
	value, _ := strconv.Atoi(m[2])
	return Number{Prefix: m[1], Value: value, digits: m[2]}, true
}

func (n Number) String() string {
	return n.Prefix + "-" + n.digits
}

// FANZA search does not understand hyphens; cids pad the number to five digits.
func (n Number) searchWord() string {
	return fmt.Sprintf("%s%05d", strings.ToLower(n.Prefix), n.Value)
}

// matches rejects variants such as MIDV-001ai, whose makerContentId carries a suffix.
func (n Number) matches(makerContentID string) bool {
	other, ok := ParseNumber(makerContentID)
	return ok && other.Prefix == n.Prefix && other.Value == n.Value
}
