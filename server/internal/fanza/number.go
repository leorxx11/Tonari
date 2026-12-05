package fanza

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

var (
	numberPattern = regexp.MustCompile(`^(\d{0,3}[A-Z]{2,6})-(\d{3,5})$`)
	// A maker's code may carry a suffix after the digits marking a variant
	// of the same work: START-023-V (with bonus footage), MIDV-001ai (AI remaster).
	makerCodePattern = regexp.MustCompile(`^(\d{0,3}[A-Z]{2,6})-(\d{3,5})(\D.*)?$`)
)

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

// parseMakerCode reads a work's makerContentId as its product code and the
// suffix that marks a variant, empty for the work itself.
func parseMakerCode(s string) (Number, string, bool) {
	m := makerCodePattern.FindStringSubmatch(strings.ToUpper(s))
	if m == nil {
		return Number{}, "", false
	}
	value, _ := strconv.Atoi(m[2])
	return Number{Prefix: m[1], Value: value, digits: m[2]}, m[3], true
}

func (n Number) String() string {
	return n.Prefix + "-" + n.digits
}

// FANZA search does not understand hyphens; cids pad the number to five digits.
func (n Number) searchWord() string {
	return fmt.Sprintf("%s%05d", strings.ToLower(n.Prefix), n.Value)
}

// match tells whether makerContentID is this number, and whether exactly or
// as a variant such as START-023-V. FANZA may pad the digits: START-0190.
func (n Number) match(makerContentID string) (same, exact bool) {
	other, suffix, ok := parseMakerCode(makerContentID)
	same = ok && other.Prefix == n.Prefix && other.Value == n.Value
	return same, same && suffix == ""
}
