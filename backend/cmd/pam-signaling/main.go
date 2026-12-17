// Command pam-signaling serves the receiver and pairs WebRTC peers behind Caddy.
package main

import (
	"context"
	"errors"
	"flag"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/signal"
	"syscall"
	"time"

	"pampunk.studio/tiktok/internal/signaling"
)

func main() {
	if err := run(); err != nil {
		log.Fatal(err)
	}
}

func run() error {
	address := flag.String("listen", "127.0.0.1:18081", "IPv4 loopback address and port")
	origin := flag.String("origin", os.Getenv("PAM_TRANSFER_ORIGIN"), "public HTTPS origin, or http://127.0.0.1:port for local tests")
	flag.Parse()
	addr, err := netip.ParseAddrPort(*address)
	if err != nil || addr.Addr().String() != "127.0.0.1" || addr.Port() == 0 {
		return errors.New("expected a listener on 127.0.0.1 with a nonzero port")
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	handler, err := signaling.New(ctx, signaling.Config{
		Origin:     *origin,
		STUNURLs:   os.Getenv("PAM_STUN_URLS"),
		TURNURLs:   os.Getenv("PAM_TURN_URLS"),
		TURNSecret: os.Getenv("PAM_TURN_SECRET"),
	})
	if err != nil {
		return err
	}

	ln, err := net.Listen("tcp4", *address)
	if err != nil {
		return errors.New("signaling port unavailable")
	}
	defer ln.Close()
	server := &http.Server{
		Handler: handler, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second,
		WriteTimeout: 10 * time.Second, IdleTimeout: 45 * time.Second, MaxHeaderBytes: 8192,
		// The default HTTP error logger may include a client's address.
		ErrorLog: log.New(io.Discard, "", 0),
	}
	exit := make(chan error, 1)
	go func() { exit <- server.Serve(ln) }()
	select {
	case <-ctx.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		return server.Shutdown(shutdown)
	case <-exit:
		return errors.New("signaling listener stopped")
	}
}
