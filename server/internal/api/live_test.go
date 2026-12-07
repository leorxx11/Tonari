//go:build live

package api

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/leorxx11/Tonari/server/internal/dlsite"
	"github.com/leorxx11/Tonari/server/internal/fanza"
)

// call sends a GET, or a POST when there is a body, to a server reading the real sites.
func call(t *testing.T, path, body string, out any) {
	t.Helper()
	method := http.MethodGet
	if body != "" {
		method = http.MethodPost
	}
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Authorization", "Bearer "+testToken)
	rec := httptest.NewRecorder()
	New([]string{testToken}, fanza.NewClient(), dlsite.NewClient()).ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("%s: status %d: %s", path, rec.Code, rec.Body)
	}
	if err := json.Unmarshal(rec.Body.Bytes(), out); err != nil {
		t.Fatalf("%s: %v", path, err)
	}
}

// downloads checks that each file's first bytes can be fetched.
func downloads(t *testing.T, urls ...string) {
	t.Helper()
	for _, url := range urls {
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

// TestLiveFanza and TestLiveDLsite run against the real sites (go test -tags
// live ./...) to catch site changes; FANZA needs a Japanese IP.
func TestLiveFanza(t *testing.T) {
	get := func(path string, out any) {
		t.Helper()
		call(t, path, "", out)
	}

	var match struct{ Candidates []fanza.Candidate }
	get("/v1/fanza/match?number=MIDV-001", &match)
	if len(match.Candidates) < 2 || match.Candidates[0].CID != "midv00001" {
		t.Errorf("match MIDV-001: %+v", match.Candidates)
	}

	var work fanza.Work
	get("/v1/fanza/works/ssis00001?fresh=1", &work)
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

	// FANZA breaks description lines with <br>; the API gives plain text.
	var broken fanza.Work
	get("/v1/fanza/works/mida00359", &broken)
	if strings.Contains(broken.Description, "<br") || !strings.Contains(broken.Description, "\n") {
		t.Errorf("work mida00359 description: %q", broken.Description)
	}

	var reviews fanza.ReviewPage
	get("/v1/fanza/works/ssis00001/reviews?sort=helpful", &reviews)
	if len(reviews.Reviews) == 0 || reviews.Reviews[0].Comment == "" || !reviews.HasMore {
		t.Errorf("reviews: %d, hasMore %v", len(reviews.Reviews), reviews.HasMore)
	}

	lists := map[string]func(fanza.ListPage) bool{
		"/v1/fanza/ranking?term=daily":          func(l fanza.ListPage) bool { return *l.Items[0].Rank == 1 },
		"/v1/fanza/ranking?term=monthly&page=5": func(l fanza.ListPage) bool { return *l.Items[0].Rank == 81 && !l.HasMore },
		"/v1/fanza/new": func(l fanza.ListPage) bool {
			return l.Items[0].ReleaseStatus == nil || *l.Items[0].ReleaseStatus != "preOrder"
		},
		"/v1/fanza/sale":                      func(l fanza.ListPage) bool { return l.Items[0].Price.SaleEndsAt != nil },
		"/v1/fanza/search?q=SSIS&sort=newest": func(l fanza.ListPage) bool { return *l.Total > 0 },
		"/v1/fanza/search?q=SSIS-001":         func(l fanza.ListPage) bool { return l.Items[0].CID == "ssis00001" },
		"/v1/fanza/actresses/1006229/works":   func(l fanza.ListPage) bool { return *l.Total > 0 },
	}
	for path, check := range lists {
		var list fanza.ListPage
		get(path, &list)
		// Compilations carry no product code, so only most items need one.
		numbered := 0
		for _, item := range list.Items {
			if item.Number != nil {
				numbered++
			}
		}
		if len(list.Items) == 0 || numbered*2 < len(list.Items) || list.Items[0].FrontCoverURL == "" || list.Items[0].Price == nil || !check(list) {
			t.Errorf("%s: %d items, %d with a number, first %+v", path, len(list.Items), numbered, list.Items)
		}
	}

	var stats struct{ Items []fanza.WorkStats }
	call(t, "/v1/fanza/stats/batch", `{"cids":["ssis00001","nope00000"]}`, &stats)
	if len(stats.Items) != 1 || stats.Items[0].CID != "ssis00001" || stats.Items[0].WishlistCount == 0 || stats.Items[0].Rating.Total == 0 {
		t.Errorf("stats/batch: %+v", stats.Items)
	}

	var sample struct{ URL string }
	get("/v1/fanza/works/ssis00001/sample", &sample)
	downloads(t, sample.URL, work.CoverURL)
}

func TestLiveDLsite(t *testing.T) {
	get := func(path string, out any) {
		t.Helper()
		call(t, path, "", out)
	}

	var work dlsite.Work
	get("/v1/dlsite/works/RJ01560714", &work)
	checks := map[string]bool{
		"titleRomaji":          work.TitleRomaji != nil,
		"originalProductId":    work.OriginalProductID == nil,
		"circle":               work.CircleID != nil && work.CircleName != nil,
		"releaseDate":          work.ReleaseDate != nil && *work.ReleaseDate == "2026-02-09",
		"voiceActors":          len(work.VoiceActors) == 1,
		"illustrators":         len(work.Illustrators) == 1,
		"scenarioWriters":      len(work.ScenarioWriters) == 1,
		"ageRating":            work.AgeRating != nil,
		"workType":             work.WorkType != nil && *work.WorkType == "SOU" && work.WorkTypeName != nil,
		"fileFormats":          len(work.FileFormats) == 2,
		"supportedLanguages":   len(work.SupportedLanguages) > 0,
		"genres":               len(work.Genres) > 0 && work.Genres[0].ID != nil,
		"fileSize":             work.FileSize != nil,
		"descriptionHtml":      work.DescriptionHTML != nil,
		"sampleImageUrls":      len(work.SampleImageURLs) == 5,
		"descriptionImageUrls": len(work.DescriptionImageURLs) == 4,
	}
	for field, ok := range checks {
		if !ok {
			t.Errorf("work RJ01560714: %s is off", field)
		}
	}

	var translation dlsite.Work
	get("/v1/dlsite/works/RJ01565334", &translation)
	if translation.OriginalProductID == nil || translation.Title == work.Title || len(translation.SampleImageURLs) != 5 || len(translation.VoiceActors) != 1 {
		t.Errorf("translation RJ01565334: %+v", translation)
	}

	lists := map[string]int{
		"/v1/dlsite/ranking?floor=maniax&term=day":                                             100,
		"/v1/dlsite/ranking?floor=home&term=month":                                             100,
		"/v1/dlsite/new?floor=maniax":                                                          30,
		"/v1/dlsite/sale?floor=home&page=2":                                                    30,
		"/v1/dlsite/search?floor=maniax&q=%E8%80%B3+%E3%81%8B%E3%81%8D&sort=reviews":           30,
		"/v1/dlsite/search?floor=maniax&creator=%E6%9F%9A%E6%9C%A8%E3%81%A4%E3%81%B0%E3%82%81": 30,
		"/v1/dlsite/search?floor=maniax&circle=Rad.Revel":                                      30,
		"/v1/dlsite/search?floor=maniax&genre=068":                                             30,
	}
	for path, size := range lists {
		var list dlsite.ListPage
		get(path, &list)
		// A withdrawn work or two may be missing.
		if len(list.Items) < size*9/10 || list.Total < size || list.Items[0].Title == "" || list.Items[0].Circle == nil || list.Items[0].Price == nil {
			t.Errorf("%s: %d of %d works", path, len(list.Items), list.Total)
		}
	}

	var stats struct{ Items []dlsite.Stats }
	call(t, "/v1/dlsite/stats/batch", `{"productIds":["RJ01560714","RJ00000001"]}`, &stats)
	if len(stats.Items) != 1 || stats.Items[0].DLCount == nil || stats.Items[0].RateAverage == nil || stats.Items[0].Price == nil || stats.Items[0].RankDay == nil {
		t.Errorf("stats/batch: %+v", stats.Items)
	}

	var audio, video dlsite.Sample
	get("/v1/dlsite/works/RJ01565334/sample", &audio)
	get("/v1/dlsite/works/RJ328940/sample", &video)
	if len(audio.Tracks) == 0 || len(video.Videos) == 0 {
		t.Fatalf("samples: %+v, %+v", audio, video)
	}
	downloads(t, work.MainImageURL, audio.Tracks[0].URL, video.Videos[0].URL)
}
