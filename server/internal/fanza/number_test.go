package fanza

import "testing"

func TestParseNumber(t *testing.T) {
	valid := map[string]string{
		"ssis-001":    "SSIS-001",
		"START-190":   "START-190",
		"3DSVR-0001":  "3DSVR-0001",
		"300MIUM-001": "300MIUM-001",
		"VRKM-1998":   "VRKM-1998",
	}
	for input, want := range valid {
		n, ok := ParseNumber(input)
		if !ok || n.String() != want {
			t.Errorf("ParseNumber(%q) = %q, %v; want %q", input, n, ok, want)
		}
	}
	for _, input := range []string{"", "SSIS001", "SSIS-01", "SSIS-000001", "ABCDEFG-001", "RJ01234567", "MIDV-001ai"} {
		if n, ok := ParseNumber(input); ok {
			t.Errorf("ParseNumber(%q) = %q; want invalid", input, n)
		}
	}
}

func TestSearchWord(t *testing.T) {
	cases := map[string]string{
		"SSIS-001":   "ssis00001",
		"START-190":  "start00190",
		"3DSVR-0001": "3dsvr00001",
		"VRKM-1998":  "vrkm01998",
	}
	for input, want := range cases {
		n, _ := ParseNumber(input)
		if got := n.searchWord(); got != want {
			t.Errorf("searchWord(%q) = %q; want %q", input, got, want)
		}
	}
}

func TestMatches(t *testing.T) {
	cases := []struct {
		number, makerContentID string
		want                   bool
	}{
		{"SSIS-001", "SSIS-001", true},
		{"START-190", "START-0190", true},
		{"MIDV-001", "MIDV-001", true},
		{"MIDV-001", "MIDV-001ai", false},
		{"MIDV-001", "SDMIDV-001", false},
		{"ABP-001", "SDABP-001", false},
		{"SSIS-001", "SSIS-010", false},
	}
	for _, c := range cases {
		n, _ := ParseNumber(c.number)
		if got := n.matches(c.makerContentID); got != c.want {
			t.Errorf("%s matches %q = %v; want %v", c.number, c.makerContentID, got, c.want)
		}
	}
}
