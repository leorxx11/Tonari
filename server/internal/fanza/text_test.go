package fanza

import "testing"

func TestPlainText(t *testing.T) {
	cases := map[string]string{
		"one<br>two":                           "one\ntwo",
		"one<br><br>two":                       "one\n\ntwo",
		"one<br><br><br><br><br>two<BR/>three": "one\n\ntwo\nthree",
		"<br>one <br /> two<br><br>":           "one\ntwo",
		"no breaks":                            "no breaks",
	}
	for in, want := range cases {
		if got := plainText(in); got != want {
			t.Errorf("plainText(%q) = %q, want %q", in, got, want)
		}
	}
}
