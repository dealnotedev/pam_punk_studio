package main

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"pampunk.studio/tiktok/internal/service"
	"pampunk.studio/tiktok/internal/tiktok"
)

func main() {
	if err := run(); err != nil {
		log.Fatal(err)
	}
}

func auditSetting(value string) (bool, error) {
	switch value {
	case "", "false":
		return false, nil
	case "true":
		return true, nil
	default:
		return false, errors.New("PAM_TIKTOK_AUDITED must be true or false")
	}
}

func run() error {
	port := flag.Int("port", 18080, "HTTP port on 127.0.0.1, behind TLS on a server")
	dir := flag.String("data", "data", "Private directory for the SQLite database")
	check := flag.Bool("check", false, "Check SQLite, encryption and HTTP on loopback, then exit without TikTok requests")
	watchInput := flag.Bool("watch-stdin", false, "Stop when the desktop launcher closes its input pipe")
	waitConfig := flag.Bool("wait-config", false, "Serve only liveness checks if both TikTok credentials are absent")
	flag.Parse()
	if *port < 1 || *port > 65535 {
		return errors.New("invalid port")
	}
	audited, err := auditSetting(os.Getenv("PAM_TIKTOK_AUDITED"))
	if err != nil {
		return err
	}

	var key, secret string
	var storage []byte
	if *check {
		tmp, err := os.MkdirTemp("", "pam-tiktok-check-")
		if err != nil {
			return errors.New("cannot create temporary state directory")
		}
		defer os.RemoveAll(tmp)
		*dir = tmp
		storage = make([]byte, 32)
		rand.Read(storage)
		key = "preflight"
	} else {
		key = strings.TrimSpace(os.Getenv("TIKTOK_CLIENT_KEY"))
		secret = strings.TrimSpace(os.Getenv("TIKTOK_CLIENT_SECRET"))
		storage, err = base64.StdEncoding.DecodeString(os.Getenv("PAM_STORAGE_KEY"))
		credentialsMissing := *waitConfig && key == "" && secret == ""
		if (!credentialsMissing && (key == "" || secret == "")) || err != nil || len(storage) != 32 {
			return errors.New("set TIKTOK_CLIENT_KEY, TIKTOK_CLIENT_SECRET and PAM_STORAGE_KEY (32 random bytes, base64)")
		}
		if credentialsMissing {
			log.Print("TikTok credentials not configured. Only the health check is available.")
		}
	}

	if err := os.MkdirAll(*dir, 0700); err != nil {
		return errors.New("cannot create data directory")
	}
	database := filepath.Join(*dir, "pam.sqlite")
	f, err := os.OpenFile(database, os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return errors.New("cannot open database file")
	}
	if err = f.Close(); err != nil {
		return errors.New("cannot close database file")
	}
	db, err := service.Open(database, storage, key)
	if err != nil {
		return errors.New("cannot initialize database")
	}
	defer db.Close()
	if err = db.Purge(time.Now()); err != nil {
		return errors.New("database cleanup failed")
	}

	var provider service.Provider
	if !*check && key != "" && secret != "" {
		provider = tiktok.New(key, secret, nil)
	}
	api := service.New(db, provider, key, audited)
	addr := "127.0.0.1:" + strconv.Itoa(*port)
	listener, err := net.Listen("tcp4", addr)
	if err != nil {
		return errors.New("loopback port unavailable")
	}
	defer listener.Close()
	// Only the local client or a reverse proxy explicitly targeting the
	// loopback address may use the service. Reject DNS rebinding requests.
	loopback := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != addr {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		api.ServeHTTP(w, r)
	})
	server := &http.Server{
		Handler: loopback, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second,
		WriteTimeout: 35 * time.Second, IdleTimeout: 45 * time.Second, MaxHeaderBytes: 8192,
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if *watchInput {
		go func() {
			_, _ = io.Copy(io.Discard, os.Stdin)
			stop()
		}()
	}
	exit := make(chan error, 1)
	go func() { exit <- server.Serve(listener) }()
	if *check {
		defer server.Close()
		client := http.Client{Timeout: 3 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}}
		for path, status := range map[string]int{"/healthz": 200, "/readyz": 503, "/v1/config": 503} {
			resp, err := client.Get("http://" + addr + path)
			if err != nil {
				return errors.New("loopback test failed")
			}
			resp.Body.Close()
			if resp.StatusCode != status {
				return errors.New("unexpected preflight response")
			}
		}
		fmt.Println("Preflight OK: private SQLite, AES-GCM, loopback HTTP and disabled OAuth")
		return nil
	}

	log.Printf("Pam Punk Studio TikTok service listening on %s (audited=%t)", addr, audited)
	tick := time.NewTicker(time.Hour)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			shutdown, cancel := context.WithTimeout(context.Background(), 30*time.Second)
			defer cancel()
			return server.Shutdown(shutdown)
		case <-tick.C:
			if db.Purge(time.Now()) != nil {
				log.Print("database cleanup failed")
			}
		case <-exit:
			return errors.New("HTTP listener stopped")
		}
	}
}
