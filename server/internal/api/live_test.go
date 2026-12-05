//go:build live

package api

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/leorxx11/Tonari/server/internal/fanza"
)

// TestLive runs against the real sites (go test -tags live ./...) to catch site changes; it needs a Japanese IP.
func TestLive(t *testing.T) {
	h := New(testToken, fanza.NewClient())
	get := func(path string, out any) {
		t.Helper()
		req := httptest.NewRequest(http.MethodGet, path, nil)
		req.Header.Set("Authorization", "Bearer "+testToken)
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != 200 {
			t.Fatalf("%s: status %d: %s", path, rec.Code, rec.Body)
		}
		if err := json.Unmarshal(rec.Body.Bytes(), out); err != nil {
			t.Fatalf("%s: %v", path, err)
		}
	}

	var match struct{ Candidates []fanza.Candidate }
	get("/v1/fanza/match?number=MIDV-001", &match)
	if len(match.Candidates) < 2 || match.Candidates[0].CID != "midv00001" {
		t.Errorf("match MIDV-001: %+v", match.Candidates)
	}

	var work fanza.Work
	get("/v1/fanza/works/ssis00001", &work)
	checks := map[string]bool{
		"number":         work.Number == "SSIS-001",
		"title":          work.Title != "",
		"description":    work.Description != "",
		"contentType":    work.ContentType == "2d",
		"releasedAt":     work.ReleasedAt != nil,
		"duration":       work.DurationSeconds > 0,
		"actresses":      len(work.Actresses) > 0 && work.Actresses[0].Ruby != "" && work.Actresses[0].ImageURL != "",
		"directors":      len(work.Directors) > 0,
		"maker":          work.Maker != nil,
		"label":          work.Label != nil,
		"genres":         len(work.Genres) > 0,
		"relatedTags":    len(work.RelatedTags) > 0,
		"covers":         work.CoverURL != "" && work.FrontCoverURL != "",
		"sampleImages":   len(work.SampleImages) > 0,
		"hasSampleMovie": work.HasSampleMovie,
		"wishlistCount":  work.WishlistCount > 0,
		"rating":         work.Rating.Total > 0 && work.Rating.Distribution[4] > 0,
	}
	for field, ok := range checks {
		if !ok {
			t.Errorf("work ssis00001: %s missing", field)
		}
	}

	var reviews fanza.ReviewPage
	get("/v1/fanza/works/ssis00001/reviews?sort=helpful", &reviews)
	if len(reviews.Reviews) == 0 || reviews.Reviews[0].Comment == "" || !reviews.HasMore {
		t.Errorf("reviews: %d, hasMore %v", len(reviews.Reviews), reviews.HasMore)
	}

	var sample struct{ URL string }
	get("/v1/fanza/works/ssis00001/sample", &sample)
	for _, url := range []string{sample.URL, work.CoverURL} {
		req, _ := http.NewRequest(http.MethodGet, url, nil)
		req.Header.Set("Range", "bytes=0-1023")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Errorf("%s: %v", url, err)
			continue
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
			t.Errorf("%s: status %d", url, resp.StatusCode)
		}
	}
}
