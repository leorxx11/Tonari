package fanza

import (
	"context"
	"encoding/json"
	"fmt"
	"regexp"
	"slices"
	"strings"
	"time"
)

const (
	searchLimit     = 30
	reviewPageSize  = 10
	StatsBatchLimit = 20
)

type Named struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type Actress struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Ruby     string `json:"ruby"`
	ImageURL string `json:"imageUrl"`
}

type Candidate struct {
	CID             string    `json:"cid"`
	Number          string    `json:"number"`
	Title           string    `json:"title"`
	CoverURL        string    `json:"coverUrl"`
	DeliveryStartAt time.Time `json:"deliveryStartAt"`
	Actresses       []string  `json:"actresses"`
}

type Work struct {
	CID             string        `json:"cid"`
	Number          string        `json:"number"`
	Title           string        `json:"title"`
	Description     string        `json:"description"`
	ReleaseStatus   *string       `json:"releaseStatus"`
	Exclusive       bool          `json:"exclusive"`
	ContentType     string        `json:"contentType"`
	DeliveryStartAt time.Time     `json:"deliveryStartAt"`
	ReleasedAt      *time.Time    `json:"releasedAt"`
	DurationSeconds int           `json:"durationSeconds"`
	Actresses       []Actress     `json:"actresses"`
	Directors       []Named       `json:"directors"`
	Series          *Named        `json:"series"`
	Maker           *Named        `json:"maker"`
	Label           *Named        `json:"label"`
	Genres          []Named       `json:"genres"`
	RelatedTags     [][]Named     `json:"relatedTags"`
	CoverURL        string        `json:"coverUrl"`
	FrontCoverURL   string        `json:"frontCoverUrl"`
	SampleImages    []SampleImage `json:"sampleImages"`
	HasSampleMovie  bool          `json:"hasSampleMovie"`
	RankWeek        *int          `json:"rankWeek"`
	RankMonth       *int          `json:"rankMonth"`
	WishlistCount   int           `json:"wishlistCount"`
	Rating          Rating        `json:"rating"`
}

type SampleImage struct {
	URL          string `json:"url"`
	ThumbnailURL string `json:"thumbnailUrl"`
}

type Rating struct {
	Average          float64 `json:"average"`
	Total            int     `json:"total"`
	WithCommentTotal int     `json:"withCommentTotal"`
	// Distribution[0] counts one-star ratings, Distribution[4] five-star ones.
	Distribution [5]int `json:"distribution"`
}

type WorkStats struct {
	CID           string `json:"cid"`
	RankWeek      *int   `json:"rankWeek"`
	RankMonth     *int   `json:"rankMonth"`
	WishlistCount int    `json:"wishlistCount"`
	Rating        Rating `json:"rating"`
}

type reviewSummaryData struct {
	Average          float64
	Total            int
	WithCommentTotal int
	Distributions    []struct{ Rating, Total int }
}

func (r reviewSummaryData) rating() Rating {
	out := Rating{
		Average:          r.Average,
		Total:            r.Total,
		WithCommentTotal: r.WithCommentTotal,
	}
	for _, d := range r.Distributions {
		out.Distribution[d.Rating-1] = d.Total
	}
	return out
}

type Review struct {
	ID           string    `json:"id"`
	Title        string    `json:"title"`
	Rating       int       `json:"rating"`
	Nickname     string    `json:"nickname"`
	Comment      string    `json:"comment"`
	HelpfulCount int       `json:"helpfulCount"`
	Purchased    bool      `json:"purchased"`
	PublishedAt  time.Time `json:"publishedAt"`
}

type ReviewPage struct {
	Reviews []Review `json:"reviews"`
	HasMore bool     `json:"hasMore"`
}

var (
	reviewSorts     = map[string]string{"helpful": "HELPFUL_COUNT_DESC", "newest": "RELEASE_DESC", "rating": "VALUE_DESC"}
	releaseStatuses = map[string]string{"PRE_ORDER": "preOrder", "LATEST_RELEASE": "new"}
	contentTypes    = map[string]string{"TWO_DIMENSION": "2d", "VR": "vr"}
)

func ValidReviewSort(sort string) bool {
	_, ok := reviewSorts[sort]
	return ok
}

type movie struct{ HighestMovieURL string }

type samples struct {
	Sample2DMovie *movie
	SampleVRMovie *movie
}

func (s samples) url() string {
	for _, m := range []*movie{s.Sample2DMovie, s.SampleVRMovie} {
		if m != nil && m.HighestMovieURL != "" {
			return m.HighestMovieURL
		}
	}
	return ""
}

type candidateData struct {
	ID                string
	MakerContentID    string
	Title             string
	DeliveryStartDate time.Time
	PackageImage      struct{ MediumURL string }
	Actresses         []struct{ Name string }
}

type MatchResult struct {
	// Candidates carry the number as their product code: exact ones first,
	// then variants such as START-023-V; newest delivery first within each.
	Candidates []Candidate `json:"candidates"`
	// Others are the rest of what the search found, newest delivery first.
	Others []Candidate `json:"others"`
}

// Match searches FANZA's digital works for the number.
func (c *Client) Match(ctx context.Context, n Number) (*MatchResult, error) {
	var search struct {
		LegacySearchPPV struct {
			Result struct {
				Contents []struct{ ID string }
			}
		}
	}
	if err := c.query(ctx, searchQuery, map[string]any{"queryWord": n.searchWord(), "limit": searchLimit}, &search); err != nil {
		return nil, err
	}
	result := &MatchResult{Candidates: []Candidate{}, Others: []Candidate{}}
	contents := search.LegacySearchPPV.Result.Contents
	if len(contents) == 0 {
		return result, nil
	}
	ids := make([]string, len(contents))
	for i, content := range contents {
		ids[i] = content.ID
	}
	query, variables := candidatesQuery(ids)
	var batch map[string]*candidateData
	if err := c.query(ctx, query, variables, &batch); err != nil {
		return nil, err
	}
	var exact, variants []Candidate
	for i := range ids {
		d := batch[fmt.Sprintf("c%d", i)]
		if d == nil {
			continue
		}
		actresses := make([]string, len(d.Actresses))
		for j, a := range d.Actresses {
			actresses[j] = a.Name
		}
		candidate := Candidate{
			CID:             d.ID,
			Number:          d.MakerContentID,
			Title:           d.Title,
			CoverURL:        d.PackageImage.MediumURL,
			DeliveryStartAt: d.DeliveryStartDate.UTC(),
			Actresses:       actresses,
		}
		switch same, isExact := n.match(d.MakerContentID); {
		case isExact:
			exact = append(exact, candidate)
		case same:
			variants = append(variants, candidate)
		default:
			result.Others = append(result.Others, candidate)
		}
	}
	for _, group := range [][]Candidate{exact, variants, result.Others} {
		slices.SortStableFunc(group, func(a, b Candidate) int { return b.DeliveryStartAt.Compare(a.DeliveryStartAt) })
	}
	result.Candidates = append(append(result.Candidates, exact...), variants...)
	return result, nil
}

func (c *Client) Work(ctx context.Context, cid string) (*Work, error) {
	var data struct {
		PPVContent *struct {
			samples
			ID                  string
			MakerContentID      string
			Title               string
			Description         string
			IsExclusiveDelivery bool
			ReleaseStatus       string
			ContentType         string
			DeliveryStartDate   time.Time
			MakerReleasedAt     *time.Time
			Duration            int
			Actresses           []struct{ ID, Name, NameRuby, ImageURL string }
			Directors           []Named
			Series              *Named
			Maker               *Named
			Label               *Named
			Genres              []Named
			// A union: a ContentTagGroup carries Tags, a single ContentTag carries ID and Name.
			RelatedTags []struct {
				Tags     []Named
				ID, Name string
			}
			PackageImage   struct{ LargeURL, MediumURL string }
			SampleImages   []struct{ ImageURL, LargeImageURL string }
			WeeklyRanking  *int
			MonthlyRanking *int
			WishlistCount  int
		}
		ReviewSummary reviewSummaryData
	}
	if err := c.query(ctx, workQuery, map[string]any{"id": cid}, &data); err != nil {
		return nil, err
	}
	p := data.PPVContent
	if p == nil {
		return nil, ErrNotFound
	}
	w := &Work{
		CID:             p.ID,
		Number:          p.MakerContentID,
		Title:           p.Title,
		Description:     plainText(p.Description),
		Exclusive:       p.IsExclusiveDelivery,
		ContentType:     contentTypes[p.ContentType],
		DeliveryStartAt: p.DeliveryStartDate.UTC(),
		DurationSeconds: p.Duration,
		Actresses:       make([]Actress, len(p.Actresses)),
		Directors:       orEmpty(p.Directors),
		Series:          p.Series,
		Maker:           p.Maker,
		Label:           p.Label,
		Genres:          orEmpty(p.Genres),
		RelatedTags:     make([][]Named, len(p.RelatedTags)),
		CoverURL:        p.PackageImage.LargeURL,
		FrontCoverURL:   p.PackageImage.MediumURL,
		SampleImages:    make([]SampleImage, len(p.SampleImages)),
		HasSampleMovie:  p.url() != "",
		RankWeek:        p.WeeklyRanking,
		RankMonth:       p.MonthlyRanking,
		WishlistCount:   p.WishlistCount,
		Rating:          data.ReviewSummary.rating(),
	}
	if status, ok := releaseStatuses[p.ReleaseStatus]; ok {
		w.ReleaseStatus = &status
	}
	if p.MakerReleasedAt != nil {
		released := p.MakerReleasedAt.UTC()
		w.ReleasedAt = &released
	}
	for i, a := range p.Actresses {
		w.Actresses[i] = Actress{ID: a.ID, Name: a.Name, Ruby: a.NameRuby, ImageURL: a.ImageURL}
	}
	for i, t := range p.RelatedTags {
		if t.Tags != nil {
			w.RelatedTags[i] = t.Tags
		} else {
			w.RelatedTags[i] = []Named{{ID: t.ID, Name: t.Name}}
		}
	}
	for i, s := range p.SampleImages {
		w.SampleImages[i] = SampleImage{URL: s.LargeImageURL, ThumbnailURL: s.ImageURL}
	}
	return w, nil
}

// BatchStats fetches rating, wishlist and ranking for up to StatsBatchLimit
// works in one request; missing or delisted works are omitted.
func (c *Client) BatchStats(ctx context.Context, cids []string) ([]WorkStats, error) {
	items := []WorkStats{}
	if len(cids) == 0 {
		return items, nil
	}
	query, variables := statsQuery(cids)
	var batch map[string]json.RawMessage
	if err := c.query(ctx, query, variables, &batch); err != nil {
		return nil, err
	}
	for i := range cids {
		var content *struct {
			ID             string
			WeeklyRanking  *int
			MonthlyRanking *int
			WishlistCount  int
		}
		var review *reviewSummaryData
		if err := json.Unmarshal(batch[fmt.Sprintf("c%d", i)], &content); err != nil {
			return nil, err
		}
		if err := json.Unmarshal(batch[fmt.Sprintf("r%d", i)], &review); err != nil {
			return nil, err
		}
		if content == nil {
			continue
		}
		item := WorkStats{
			CID:           content.ID,
			RankWeek:      content.WeeklyRanking,
			RankMonth:     content.MonthlyRanking,
			WishlistCount: content.WishlistCount,
		}
		if review != nil {
			item.Rating = review.rating()
		}
		items = append(items, item)
	}
	return items, nil
}

// Reviews returns one page of reviews; page starts at 1. sort must pass ValidReviewSort.
func (c *Client) Reviews(ctx context.Context, cid, sort string, page int) (*ReviewPage, error) {
	var data struct {
		Reviews struct {
			Items []struct {
				ID           string
				Title        string
				Rating       int
				Nickname     string
				IsPurchased  bool
				Comment      string
				HelpfulCount int
				PublishDate  time.Time
			}
		}
	}
	variables := map[string]any{
		"id":     cid,
		"sort":   reviewSorts[sort],
		"offset": (page - 1) * reviewPageSize,
		"limit":  reviewPageSize + 1,
	}
	if err := c.query(ctx, reviewsQuery, variables, &data); err != nil {
		return nil, err
	}
	items := data.Reviews.Items
	result := &ReviewPage{HasMore: len(items) > reviewPageSize}
	items = items[:min(len(items), reviewPageSize)]
	result.Reviews = make([]Review, len(items))
	for i, r := range items {
		result.Reviews[i] = Review{
			ID:           r.ID,
			Title:        r.Title,
			Rating:       r.Rating,
			Nickname:     r.Nickname,
			Comment:      r.Comment,
			HelpfulCount: r.HelpfulCount,
			Purchased:    r.IsPurchased,
			PublishedAt:  r.PublishDate.UTC(),
		}
	}
	return result, nil
}

// SampleURL returns a freshly signed sample movie URL; it only plays from Japanese IPs.
func (c *Client) SampleURL(ctx context.Context, cid string) (string, error) {
	var data struct{ PPVContent *samples }
	if err := c.query(ctx, sampleQuery, map[string]any{"id": cid}, &data); err != nil {
		return "", err
	}
	if data.PPVContent == nil || data.PPVContent.url() == "" {
		return "", ErrNotFound
	}
	return data.PPVContent.url(), nil
}

func orEmpty[T any](s []T) []T {
	if s == nil {
		return []T{}
	}
	return s
}

var (
	lineBreak  = regexp.MustCompile(`(?i)[ \t]*<br\s*/?>[ \t]*`)
	blankLines = regexp.MustCompile(`\n{3,}`)
)

// plainText turns a FANZA description, which breaks lines with <br> tags and
// pads paragraphs with runs of them, into text with at most one blank line
// between paragraphs.
func plainText(description string) string {
	text := lineBreak.ReplaceAllString(description, "\n")
	return strings.TrimSpace(blankLines.ReplaceAllString(text, "\n\n"))
}
