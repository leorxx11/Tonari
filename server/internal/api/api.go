package api

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strconv"
	"sync"
	"time"

	"github.com/leorxx11/Tonari/server/internal/fanza"
)

type server struct {
	token string
	fanza *fanza.Client
	cache cache
}

// handler returns a value to encode as JSON, or an error that writeError maps to a status.
type handler func(r *http.Request) (any, error)

func New(token string, fz *fanza.Client) http.Handler {
	s := &server{token: token, fanza: fz, cache: cache{entries: map[string]cacheEntry{}}}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	mux.Handle("GET /v1/fanza/match", s.serve(10*time.Minute, s.fanzaMatch))
	mux.Handle("GET /v1/fanza/works/{cid}", s.serve(24*time.Hour, s.fanzaWork))
	mux.Handle("GET /v1/fanza/works/{cid}/reviews", s.serve(10*time.Minute, s.fanzaReviews))
	mux.Handle("GET /v1/fanza/works/{cid}/sample", s.serve(0, s.fanzaSample))
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		writeError(w, http.StatusNotFound, "not_found", "no such endpoint")
	})
	return mux
}

// serve checks the token, then answers from the cache or the handler; ttl 0 disables caching.
func (s *server) serve(ttl time.Duration, h handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+s.token)) != 1 {
			writeError(w, http.StatusUnauthorized, "unauthorized", "missing or wrong token")
			return
		}
		key := r.URL.RequestURI()
		if body, ok := s.cache.get(key); ok {
			writeBody(w, http.StatusOK, body)
			return
		}
		value, err := h(r)
		if err != nil {
			var bad badRequest
			switch {
			case errors.As(err, &bad):
				writeError(w, http.StatusBadRequest, "bad_request", bad.message)
			case errors.Is(err, fanza.ErrNotFound):
				writeError(w, http.StatusNotFound, "not_found", "FANZA has no such work or sample")
			default:
				log.Printf("%s: %v", key, err)
				writeError(w, http.StatusBadGateway, "upstream", "fanza: "+err.Error())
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

type badRequest struct{ message string }

func (e badRequest) Error() string { return e.message }

func (s *server) fanzaMatch(r *http.Request) (any, error) {
	number, ok := fanza.ParseNumber(r.URL.Query().Get("number"))
	if !ok {
		return nil, badRequest{"number must look like SSIS-001"}
	}
	candidates, err := s.fanza.Match(r.Context(), number)
	if err != nil {
		return nil, err
	}
	return map[string]any{"candidates": candidates}, nil
}

func (s *server) fanzaWork(r *http.Request) (any, error) {
	return s.fanza.Work(r.Context(), r.PathValue("cid"))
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
	page := 1
	if raw := query.Get("page"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 {
			return nil, badRequest{"page must be a positive integer"}
		}
		page = n
	}
	return s.fanza.Reviews(r.Context(), r.PathValue("cid"), sort, page)
}

func (s *server) fanzaSample(r *http.Request) (any, error) {
	url, err := s.fanza.SampleURL(r.Context(), r.PathValue("cid"))
	if err != nil {
		return nil, err
	}
	return map[string]string{"url": url}, nil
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
