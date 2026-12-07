package api

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"sync"
	"time"

	"github.com/leorxx11/Tonari/server/internal/dlsite"
	"github.com/leorxx11/Tonari/server/internal/fanza"
)

type server struct {
	tokens []string
	fanza  *fanza.Client
	dlsite *dlsite.Client
	cache  cache
}

func (s *server) authorized(header string) bool {
	for _, token := range s.tokens {
		if subtle.ConstantTimeCompare([]byte(header), []byte("Bearer "+token)) == 1 {
			return true
		}
	}
	return false
}

// handler returns a value to encode as JSON, or an error that writeError maps to a status.
type handler func(r *http.Request) (any, error)

func New(tokens []string, fz *fanza.Client, dl *dlsite.Client) http.Handler {
	s := &server{tokens: tokens, fanza: fz, dlsite: dl, cache: cache{entries: map[string]cacheEntry{}}}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	mux.Handle("GET /v1/fanza/match", s.serve("FANZA", 10*time.Minute, s.fanzaMatch))
	mux.Handle("GET /v1/fanza/works/{cid}", s.serve("FANZA", 24*time.Hour, s.fanzaWork))
	mux.Handle("POST /v1/fanza/stats/batch", s.serve("FANZA", 0, s.fanzaStatsBatch))
	mux.Handle("GET /v1/fanza/works/{cid}/reviews", s.serve("FANZA", 10*time.Minute, s.fanzaReviews))
	mux.Handle("GET /v1/fanza/works/{cid}/sample", s.serve("FANZA", 0, s.fanzaSample))
	mux.Handle("GET /v1/fanza/ranking", s.serve("FANZA", time.Hour, s.fanzaRanking))
	mux.Handle("GET /v1/fanza/new", s.serve("FANZA", time.Hour, s.fanzaNew))
	mux.Handle("GET /v1/fanza/sale", s.serve("FANZA", time.Hour, s.fanzaSale))
	mux.Handle("GET /v1/fanza/search", s.serve("FANZA", 10*time.Minute, s.fanzaSearch))
	mux.Handle("GET /v1/fanza/actresses/{id}/works", s.serve("FANZA", time.Hour, s.fanzaActressWorks))
	mux.Handle("GET /v1/dlsite/works/{id}", s.serve("DLsite", 24*time.Hour, s.dlsiteWork))
	mux.Handle("GET /v1/dlsite/works/{id}/sample", s.serve("DLsite", 24*time.Hour, s.dlsiteSample))
	mux.Handle("POST /v1/dlsite/stats/batch", s.serve("DLsite", 0, s.dlsiteStatsBatch))
	mux.Handle("GET /v1/dlsite/ranking", s.serve("DLsite", time.Hour, s.dlsiteRanking))
	mux.Handle("GET /v1/dlsite/new", s.serve("DLsite", time.Hour, s.dlsiteNew))
	mux.Handle("GET /v1/dlsite/sale", s.serve("DLsite", time.Hour, s.dlsiteSale))
	mux.Handle("GET /v1/dlsite/search", s.serve("DLsite", 10*time.Minute, s.dlsiteSearch))
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		writeError(w, http.StatusNotFound, "not_found", "no such endpoint")
	})
	return mux
}

// serve checks the token, then answers from the cache or the handler; ttl 0
// disables caching, and `fresh=1` skips reading the cache while still refreshing it.
// `site` names whose fault an error is.
func (s *server) serve(site string, ttl time.Duration, h handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !s.authorized(r.Header.Get("Authorization")) {
			writeError(w, http.StatusUnauthorized, "unauthorized", "missing or wrong token")
			return
		}
		key, fresh := cacheKey(r.URL)
		if ttl > 0 && !fresh {
			if body, ok := s.cache.get(key); ok {
				writeBody(w, http.StatusOK, body)
				return
			}
		}
		value, err := h(r)
		if err != nil {
			var bad badRequest
			switch {
			case errors.As(err, &bad):
				writeError(w, http.StatusBadRequest, "bad_request", bad.message)
			case errors.Is(err, fanza.ErrNotFound), errors.Is(err, dlsite.ErrNotFound):
				writeError(w, http.StatusNotFound, "not_found", site+" has no such work or sample")
			default:
				log.Printf("%s: %v", key, err)
				writeError(w, http.StatusBadGateway, "upstream", site+": "+err.Error())
			}
			return
		}
		body, err := json.Marshal(value)
		if err != nil {
			panic(err)
		}
		if ttl > 0 {
			s.cache.set(key, body, ttl)
		}
		writeBody(w, http.StatusOK, body)
	})
}

func cacheKey(u *url.URL) (string, bool) {
	q := u.Query()
	fresh := q.Get("fresh") == "1"
	q.Del("fresh")
	if encoded := q.Encode(); encoded != "" {
		return u.Path + "?" + encoded, fresh
	}
	return u.Path, fresh
}

type badRequest struct{ message string }

func (e badRequest) Error() string { return e.message }

func (s *server) fanzaMatch(r *http.Request) (any, error) {
	number, ok := fanza.ParseNumber(r.URL.Query().Get("number"))
	if !ok {
		return nil, badRequest{"number must look like SSIS-001"}
	}
	return s.fanza.Match(r.Context(), number)
}

func (s *server) fanzaWork(r *http.Request) (any, error) {
	return s.fanza.Work(r.Context(), r.PathValue("cid"))
}

func (s *server) fanzaStatsBatch(r *http.Request) (any, error) {
	var body struct {
		CIDs []string `json:"cids"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		return nil, badRequest{"body must be JSON with cids"}
	}
	if len(body.CIDs) == 0 || len(body.CIDs) > fanza.StatsBatchLimit {
		return nil, badRequest{fmt.Sprintf("cids must contain 1 to %d items", fanza.StatsBatchLimit)}
	}
	for _, cid := range body.CIDs {
		if cid == "" {
			return nil, badRequest{"cids must not contain empty strings"}
		}
	}
	items, err := s.fanza.BatchStats(r.Context(), body.CIDs)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items}, nil
}

func (s *server) fanzaReviews(r *http.Request) (any, error) {
	query := r.URL.Query()
	sort := query.Get("sort")
	if sort == "" {
		sort = "helpful"
	}
	if !fanza.ValidReviewSort(sort) {
		return nil, badRequest{"sort must be helpful, newest or rating"}
	}
	page, err := pageParam(r)
	if err != nil {
		return nil, err
	}
	return s.fanza.Reviews(r.Context(), r.PathValue("cid"), sort, page)
}

func (s *server) fanzaRanking(r *http.Request) (any, error) {
	term := r.URL.Query().Get("term")
	if !fanza.ValidRankingTerm(term) {
		return nil, badRequest{"term must be daily, weekly or monthly"}
	}
	page, err := pageParam(r)
	if err != nil {
		return nil, err
	}
	return s.fanza.Ranking(r.Context(), term, page)
}

func (s *server) fanzaNew(r *http.Request) (any, error) {
	page, err := pageParam(r)
	if err != nil {
		return nil, err
	}
	return s.fanza.NewReleases(r.Context(), page)
}

func (s *server) fanzaSale(r *http.Request) (any, error) {
	page, err := pageParam(r)
	if err != nil {
		return nil, err
	}
	return s.fanza.Sales(r.Context(), page)
}

func (s *server) fanzaSearch(r *http.Request) (any, error) {
	query := r.URL.Query()
	word := query.Get("q")
	if word == "" {
		return nil, badRequest{"q is required"}
	}
	sort := query.Get("sort")
	if sort == "" {
		sort = "popular"
	}
	if !fanza.ValidSearchSort(sort) {
		return nil, badRequest{"sort must be popular, newest, rating or cheapest"}
	}
	page, err := pageParam(r)
	if err != nil {
		return nil, err
	}
	return s.fanza.Search(r.Context(), word, sort, page)
}

func (s *server) fanzaActressWorks(r *http.Request) (any, error) {
	page, err := pageParam(r)
	if err != nil {
		return nil, err
	}
	return s.fanza.ActressWorks(r.Context(), r.PathValue("id"), page)
}

// pageParam reads `page`, counted from 1 and 1 when left out.
func pageParam(r *http.Request) (int, error) {
	raw := r.URL.Query().Get("page")
	if raw == "" {
		return 1, nil
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < 1 {
		return 0, badRequest{"page must be a positive integer"}
	}
	return n, nil
}

func (s *server) fanzaSample(r *http.Request) (any, error) {
	url, err := s.fanza.SampleURL(r.Context(), r.PathValue("cid"))
	if err != nil {
		return nil, err
	}
	return map[string]string{"url": url}, nil
}

var productID = regexp.MustCompile(`^[A-Z]{2}\d{6,8}$`)

func dlsiteID(r *http.Request) (string, error) {
	id := r.PathValue("id")
	if !productID.MatchString(id) {
		return "", badRequest{"id must look like RJ01234567"}
	}
	return id, nil
}

func (s *server) dlsiteWork(r *http.Request) (any, error) {
	id, err := dlsiteID(r)
	if err != nil {
		return nil, err
	}
	return s.dlsite.Work(r.Context(), id)
}

func (s *server) dlsiteSample(r *http.Request) (any, error) {
	id, err := dlsiteID(r)
	if err != nil {
		return nil, err
	}
	return s.dlsite.Sample(r.Context(), id)
}

func (s *server) dlsiteStatsBatch(r *http.Request) (any, error) {
	var body struct {
		ProductIDs []string `json:"productIds"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		return nil, badRequest{"body must be JSON with productIds"}
	}
	if len(body.ProductIDs) == 0 || len(body.ProductIDs) > dlsite.StatsBatchLimit {
		return nil, badRequest{fmt.Sprintf("productIds must contain 1 to %d items", dlsite.StatsBatchLimit)}
	}
	for _, id := range body.ProductIDs {
		if !productID.MatchString(id) {
			return nil, badRequest{"productIds must look like RJ01234567"}
		}
	}
	items, err := s.dlsite.BatchStats(r.Context(), body.ProductIDs)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items}, nil
}

func (s *server) dlsiteRanking(r *http.Request) (any, error) {
	query := r.URL.Query()
	floor, term := query.Get("floor"), query.Get("term")
	if !dlsite.ValidFloor(floor) {
		return nil, badFloor
	}
	if !dlsite.ValidRankingTerm(term) {
		return nil, badRequest{"term must be day, week or month"}
	}
	return s.dlsite.Ranking(r.Context(), floor, term)
}

func (s *server) dlsiteNew(r *http.Request) (any, error) {
	return s.dlsiteList(r, dlsite.Search{Sort: "newest"})
}

func (s *server) dlsiteSale(r *http.Request) (any, error) {
	return s.dlsiteList(r, dlsite.Search{OnSale: true, Sort: "popular"})
}

func (s *server) dlsiteSearch(r *http.Request) (any, error) {
	query := r.URL.Query()
	search := dlsite.Search{
		Keyword:  query.Get("q"),
		Creator:  query.Get("creator"),
		Circle:   query.Get("circle"),
		GenreID:  query.Get("genre"),
		SeriesID: query.Get("series"),
		Sort:     query.Get("sort"),
	}
	if search.Sort == "" {
		search.Sort = "popular"
	}
	if !dlsite.ValidSort(search.Sort) {
		return nil, badRequest{"sort must be popular, newest, oldest, sales, cheapest, priciest, rating or reviews"}
	}
	return s.dlsiteList(r, search)
}

var badFloor = badRequest{"floor must be maniax or home"}

func (s *server) dlsiteList(r *http.Request, search dlsite.Search) (any, error) {
	floor := r.URL.Query().Get("floor")
	if !dlsite.ValidFloor(floor) {
		return nil, badFloor
	}
	page, err := pageParam(r)
	if err != nil {
		return nil, err
	}
	return s.dlsite.Search(r.Context(), floor, search, page)
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	body, _ := json.Marshal(value)
	writeBody(w, status, body)
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]any{"error": map[string]string{"code": code, "message": message}})
}

func writeBody(w http.ResponseWriter, status int, body []byte) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	w.Write(body)
}

type cacheEntry struct {
	body    []byte
	expires time.Time
}

type cache struct {
	mu      sync.Mutex
	entries map[string]cacheEntry
}

func (c *cache) get(key string) ([]byte, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	entry, ok := c.entries[key]
	if !ok || time.Now().After(entry.expires) {
		return nil, false
	}
	return entry.body, true
}

func (c *cache) set(key string, body []byte, ttl time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	now := time.Now()
	for k, entry := range c.entries {
		if now.After(entry.expires) {
			delete(c.entries, k)
		}
	}
	c.entries[key] = cacheEntry{body: body, expires: now.Add(ttl)}
}
