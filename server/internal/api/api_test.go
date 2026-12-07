package api

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/leorxx11/Tonari/server/internal/dlsite"
	"github.com/leorxx11/Tonari/server/internal/fanza"
)

// go test ./internal/api -record dlsite -update refreshes one site's files in both directories (fanza needs a Japanese IP).
var (
	record = flag.String("record", "", "site to call (fanza or dlsite), saving its responses under testdata/upstream")
	update = flag.Bool("update", false, "rewrite the golden responses under testdata/v1")
)

const (
	testToken   = "test-token"
	upstreamDir = "../../testdata/upstream"
	goldenDir   = "../../testdata/v1"
)

func TestMain(m *testing.M) {
	flag.Parse()
	if *record != "" {
		os.RemoveAll(filepath.Join(upstreamDir, *record))
	}
	os.Exit(m.Run())
}

func TestGolden(t *testing.T) {
	replayed := &http.Client{Transport: replay{}}
	h := New([]string{testToken}, &fanza.Client{HTTP: replayed, Endpoint: "https://api.video.dmm.co.jp/graphql"}, &dlsite.Client{HTTP: replayed})
	cases := []struct {
		golden string
		method string
		path   string
		body   string
		token  string
		status int
	}{
		{"fanza/match-SSIS-001.json", http.MethodGet, "/v1/fanza/match?number=SSIS-001", "", testToken, 200},
		{"fanza/match-START-190.json", http.MethodGet, "/v1/fanza/match?number=start-190", "", testToken, 200},
		{"fanza/match-MIDV-001.json", http.MethodGet, "/v1/fanza/match?number=MIDV-001", "", testToken, 200},
		{"fanza/match-ABP-001.json", http.MethodGet, "/v1/fanza/match?number=ABP-001", "", testToken, 200},
		{"fanza/match-START-023.json", http.MethodGet, "/v1/fanza/match?number=START-023", "", testToken, 200},
		{"fanza/work-ssis00001.json", http.MethodGet, "/v1/fanza/works/ssis00001", "", testToken, 200},
		{"fanza/stats-batch.json", http.MethodPost, "/v1/fanza/stats/batch", `{"cids":["ssis00001","nope00000"]}`, testToken, 200},
		{"fanza/reviews-ssis00001.json", http.MethodGet, "/v1/fanza/works/ssis00001/reviews?sort=newest&page=1", "", testToken, 200},
		{"fanza/sample-ssis00001.json", http.MethodGet, "/v1/fanza/works/ssis00001/sample", "", testToken, 200},
		{"fanza/ranking-daily.json", http.MethodGet, "/v1/fanza/ranking?term=daily", "", testToken, 200},
		{"fanza/new.json", http.MethodGet, "/v1/fanza/new", "", testToken, 200},
		{"fanza/sale.json", http.MethodGet, "/v1/fanza/sale?page=2", "", testToken, 200},
		{"fanza/search-4K.json", http.MethodGet, "/v1/fanza/search?q=4K&sort=newest", "", testToken, 200},
		{"fanza/actress-works.json", http.MethodGet, "/v1/fanza/actresses/1006229/works", "", testToken, 200},
		{"dlsite/work-RJ01560714.json", http.MethodGet, "/v1/dlsite/works/RJ01560714", "", testToken, 200},
		{"dlsite/work-RJ01565334.json", http.MethodGet, "/v1/dlsite/works/RJ01565334", "", testToken, 200},
		{"dlsite/stats-batch.json", http.MethodPost, "/v1/dlsite/stats/batch", `{"productIds":["RJ01560714","RJ00000001"]}`, testToken, 200},
		{"dlsite/sample-RJ01565334.json", http.MethodGet, "/v1/dlsite/works/RJ01565334/sample", "", testToken, 200},
		{"dlsite/sample-RJ328940.json", http.MethodGet, "/v1/dlsite/works/RJ328940/sample", "", testToken, 200},
		{"dlsite/ranking-day.json", http.MethodGet, "/v1/dlsite/ranking?floor=maniax&term=day", "", testToken, 200},
		{"dlsite/new.json", http.MethodGet, "/v1/dlsite/new?floor=home", "", testToken, 200},
		{"dlsite/sale.json", http.MethodGet, "/v1/dlsite/sale?floor=maniax&page=2", "", testToken, 200},
		{"dlsite/search.json", http.MethodGet, "/v1/dlsite/search?floor=maniax&q=ASMR&sort=sales", "", testToken, 200},
		{"errors/bad-id.json", http.MethodGet, "/v1/dlsite/works/SSIS-001", "", testToken, 400},
		{"errors/bad-term.json", http.MethodGet, "/v1/fanza/ranking?term=yearly", "", testToken, 400},
		{"errors/not-found.json", http.MethodGet, "/v1/fanza/works/nope00000", "", testToken, 404},
		{"errors/bad-request.json", http.MethodGet, "/v1/fanza/match?number=SSIS001", "", testToken, 400},
		{"errors/unauthorized.json", http.MethodGet, "/v1/fanza/works/ssis00001", "", "wrong", 401},
	}
	for _, c := range cases {
		t.Run(c.golden, func(t *testing.T) {
			var body io.Reader
			if c.body != "" {
				body = strings.NewReader(c.body)
			}
			req := httptest.NewRequest(c.method, c.path, body)
			req.Header.Set("Authorization", "Bearer "+c.token)
			rec := httptest.NewRecorder()
			h.ServeHTTP(rec, req)
			if rec.Code != c.status {
				t.Fatalf("status %d, want %d: %s", rec.Code, c.status, rec.Body)
			}
			var got bytes.Buffer
			if err := json.Indent(&got, rec.Body.Bytes(), "", "  "); err != nil {
				t.Fatal(err)
			}
			got.WriteByte('\n')
			file := filepath.Join(goldenDir, c.golden)
			if *update {
				os.MkdirAll(filepath.Dir(file), 0o755)
				if err := os.WriteFile(file, got.Bytes(), 0o644); err != nil {
					t.Fatal(err)
				}
				return
			}
			want, err := os.ReadFile(file)
			if err != nil {
				t.Fatal(err)
			}
			if !bytes.Equal(got.Bytes(), want) {
				t.Errorf("response differs from %s:\n%s", file, got.Bytes())
			}
		})
	}
}

func TestHealthNeedsNoToken(t *testing.T) {
	rec := httptest.NewRecorder()
	New([]string{testToken}, fanza.NewClient(), dlsite.NewClient()).ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/health", nil))
	if rec.Code != 200 {
		t.Fatalf("status %d", rec.Code)
	}
}

func TestAnyConfiguredTokenAuthorizes(t *testing.T) {
	h := New([]string{"old", "new"}, fanza.NewClient(), dlsite.NewClient())
	for token, want := range map[string]int{"old": http.StatusBadRequest, "new": http.StatusBadRequest, "other": http.StatusUnauthorized} {
		req := httptest.NewRequest(http.MethodPost, "/v1/fanza/stats/batch", strings.NewReader("not-json"))
		req.Header.Set("Authorization", "Bearer "+token)
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != want {
			t.Errorf("token %q: status %d, want %d", token, rec.Code, want)
		}
	}
}

func TestSearchTurnsProductCodesIntoFanzaWords(t *testing.T) {
	var sent string
	transport := roundTripFunc(func(req *http.Request) (*http.Response, error) {
		body, _ := io.ReadAll(req.Body)
		sent = string(body)
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(`{"data":{"legacySearchPPV":{"result":{"contents":[],"pageInfo":{"hasNext":false,"totalCount":0}}}}}`)), Request: req}, nil
	})
	h := New([]string{testToken}, &fanza.Client{HTTP: &http.Client{Transport: transport}, Endpoint: "https://fanza.test/graphql"}, dlsite.NewClient())
	for q, want := range map[string]string{"ssis-001": "ssis00001", "SSIS": "SSIS", "4K": "4K"} {
		req := httptest.NewRequest(http.MethodGet, "/v1/fanza/search?q="+q, nil)
		req.Header.Set("Authorization", "Bearer "+testToken)
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != 200 || !strings.Contains(sent, `"queryWord":"`+want+`"`) {
			t.Errorf("%s: status %d, sent %s", q, rec.Code, sent)
		}
	}
}

func TestFreshBypassesAndRefreshesCache(t *testing.T) {
	calls := 0
	transport := roundTripFunc(func(req *http.Request) (*http.Response, error) {
		calls++
		body := fmt.Sprintf(`{"data":{"ppvContent":{"id":"ssis00001","makerContentId":"SSIS-001","title":"v%d","description":"","isExclusiveDelivery":false,"releaseStatus":"","contentType":"TWO_DIMENSION","deliveryStartDate":"2021-02-18T01:00:00Z","duration":1,"actresses":[],"directors":[],"genres":[],"relatedTags":[],"packageImage":{"largeUrl":"","mediumUrl":""},"sampleImages":[],"wishlistCount":%d},"reviewSummary":{"average":0,"total":0,"withCommentTotal":0,"distributions":[]}}}`, calls, calls*10)
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(body)), Request: req}, nil
	})
	h := New([]string{testToken}, &fanza.Client{HTTP: &http.Client{Transport: transport}, Endpoint: "https://fanza.test/graphql"}, dlsite.NewClient())
	fetch := func(path string) fanza.Work {
		t.Helper()
		req := httptest.NewRequest(http.MethodGet, path, nil)
		req.Header.Set("Authorization", "Bearer "+testToken)
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != 200 {
			t.Fatalf("%s: status %d: %s", path, rec.Code, rec.Body)
		}
		var work fanza.Work
		if err := json.Unmarshal(rec.Body.Bytes(), &work); err != nil {
			t.Fatal(err)
		}
		return work
	}

	if w := fetch("/v1/fanza/works/ssis00001"); w.Title != "v1" || calls != 1 {
		t.Fatalf("first fetch: %+v, calls %d", w, calls)
	}
	if w := fetch("/v1/fanza/works/ssis00001"); w.Title != "v1" || calls != 1 {
		t.Fatalf("cached fetch: %+v, calls %d", w, calls)
	}
	if w := fetch("/v1/fanza/works/ssis00001?fresh=1"); w.Title != "v2" || calls != 2 {
		t.Fatalf("fresh fetch: %+v, calls %d", w, calls)
	}
	if w := fetch("/v1/fanza/works/ssis00001"); w.Title != "v2" || calls != 2 {
		t.Fatalf("cache should hold refreshed value: %+v, calls %d", w, calls)
	}
}

func TestStatsBatchValidation(t *testing.T) {
	h := New([]string{testToken}, fanza.NewClient(), dlsite.NewClient())
	tooMany := make([]string, fanza.StatsBatchLimit+1)
	for i := range tooMany {
		tooMany[i] = fmt.Sprintf("cid%d", i)
	}
	overLimit, _ := json.Marshal(map[string]any{"cids": tooMany})
	for _, body := range []string{"not-json", `{"cids":[]}`, `{"cids":[""]}`, string(overLimit)} {
		req := httptest.NewRequest(http.MethodPost, "/v1/fanza/stats/batch", strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+testToken)
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Errorf("body %q: status %d, want 400", body, rec.Code)
		}
	}
}

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

// replay answers from files named after a hash of the request: its body for
// FANZA's GraphQL, its address for DLsite and chobit.
type replay struct{}

func (replay) RoundTrip(req *http.Request) (*http.Response, error) {
	site, key, scrub := "dlsite", []byte(req.URL.String()), scrubDLsite
	if req.Method == http.MethodPost {
		body, err := io.ReadAll(req.Body)
		if err != nil {
			return nil, err
		}
		req.Body = io.NopCloser(bytes.NewReader(body))
		site, key, scrub = "fanza", body, scrubFanza
	}
	sum := sha256.Sum256(key)
	name := filepath.Join(upstreamDir, site, hex.EncodeToString(sum[:8]))
	if *record == site {
		resp, err := http.DefaultTransport.RoundTrip(req)
		if err != nil {
			return nil, err
		}
		data, err := io.ReadAll(resp.Body)
		resp.Body.Close()
		if err != nil {
			return nil, err
		}
		if resp.StatusCode != http.StatusOK {
			return nil, fmt.Errorf("HTTP %d for %s", resp.StatusCode, key)
		}
		if data, err = scrub(data); err != nil {
			return nil, err
		}
		file := name + ".json"
		if !json.Valid(data) {
			file = name + ".html"
		}
		os.MkdirAll(filepath.Dir(file), 0o755)
		if err := os.WriteFile(file, data, 0o644); err != nil {
			return nil, err
		}
		resp.Body = io.NopCloser(bytes.NewReader(data))
		return resp, nil
	}
	files, _ := filepath.Glob(name + ".*")
	if len(files) == 0 {
		return nil, fmt.Errorf("no recorded response for %s; run go test -record %s -update", key, site)
	}
	data, err := os.ReadFile(files[0])
	if err != nil {
		return nil, err
	}
	return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(data)), Request: req}, nil
}

// The repository is public: recorded responses keep their shape but not titles, names, tags or review text.
var (
	textKeys = map[string]bool{"title": true, "description": true, "nickname": true, "comment": true, "nameRuby": true}
	nameKeys = map[string]bool{"actresses": true, "directors": true, "series": true, "relatedTags": true, "tags": true}
)

func scrubFanza(data []byte) ([]byte, error) {
	var v any
	if err := json.Unmarshal(data, &v); err != nil {
		return nil, err
	}
	counts := map[string]int{}
	scrubValue(v, "", counts)
	out, err := json.MarshalIndent(v, "", "  ")
	return append(out, '\n'), err
}

func scrubValue(v any, parent string, counts map[string]int) {
	switch x := v.(type) {
	case map[string]any:
		for _, k := range slices.Sorted(maps.Keys(x)) {
			_, isText := x[k].(string)
			switch {
			case isText && textKeys[k]:
				counts[k]++
				x[k] = fmt.Sprintf("%s %d", k, counts[k])
			case isText && nameKeys[parent] && k == "name":
				counts[parent]++
				x[k] = fmt.Sprintf("%s %d", parent, counts[parent])
			case isText && nameKeys[parent] && k == "imageUrl":
				x[k] = "https://example.com/" + parent + ".jpg"
			default:
				scrubValue(x[k], k, counts)
			}
		}
	case []any:
		for _, item := range x {
			scrubValue(item, parent, counts)
		}
	}
}
