package main

import (
	"log"
	"net"
	"net/http"
	"os"
	"slices"
	"strings"
	"time"

	"github.com/leorxx11/Tonari/server/internal/api"
	"github.com/leorxx11/Tonari/server/internal/dlsite"
	"github.com/leorxx11/Tonari/server/internal/fanza"
)

func main() {
	// Comma-separated, so a new token can be handed out while the old one keeps working.
	tokens := strings.Split(os.Getenv("TONARI_TOKEN"), ",")
	listen := os.Getenv("TONARI_LISTEN")
	if slices.Contains(tokens, "") || listen == "" {
		log.Fatal("TONARI_TOKEN and TONARI_LISTEN are required")
	}
	ln, err := listener(listen)
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{
		Handler:           api.New(tokens, fanza.NewClient(), dlsite.NewClient()),
		ReadHeaderTimeout: 10 * time.Second,
	}
	log.Printf("listening on %s", listen)
	log.Fatal(server.Serve(ln))
}

// TONARI_LISTEN is a unix socket path when it starts with "/", otherwise a TCP address.
func listener(addr string) (net.Listener, error) {
	if !strings.HasPrefix(addr, "/") {
		return net.Listen("tcp", addr)
	}
	// A process stopped by systemd leaves its socket file behind.
	os.Remove(addr)
	return net.Listen("unix", addr)
}
