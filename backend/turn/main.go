// Command pam-turn runs the restricted Send to Phone STUN and TURN service.
package main

import (
	"context"
	"errors"
	"io"
	"log"
	"net"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/pion/logging"
	"github.com/pion/turn/v5"
	"golang.org/x/net/netutil"
	"golang.org/x/time/rate"
)

const realm = "turn.dealnote.dev"

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	ip := net.ParseIP(os.Getenv("PAM_TURN_IP")).To4()
	if ip == nil || !ip.IsGlobalUnicast() || ip.IsPrivate() {
		log.Fatal("PAM_TURN_IP must be the server's public IPv4 address")
	}
	if err := serve(ctx, ip, os.Getenv("PAM_TURN_SECRET")); err != nil {
		log.Fatal(err)
	}
}

func serve(ctx context.Context, ip net.IP, secret string) error {
	addr := net.JoinHostPort(ip.String(), "3478")
	udp, err := net.ListenPacket("udp4", addr)
	if err != nil {
		return err
	}
	defer udp.Close()
	tcp, err := net.Listen("tcp4", addr)
	if err != nil {
		return err
	}
	defer tcp.Close()
	pool := newRelayPool(ip)
	server, err := startServer(pool, secret, udp, tcp)
	if err != nil {
		return err
	}
	defer server.Close()
	log.Print("STUN and authenticated TURN ready on UDP/TCP 3478")
	tick := time.NewTicker(time.Minute)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return nil
		case <-tick.C:
			active, total, bytes := pool.stats()
			log.Printf("active=%d allocations_total=%d payload_bytes_total=%d", active, total, bytes)
		}
	}
}

func startServer(pool *relayPool, secret string, udp net.PacketConn, tcp net.Listener) (*turn.Server, error) {
	if len(strings.TrimSpace(secret)) < 32 {
		return nil, errors.New("PAM_TURN_SECRET must contain at least 32 bytes")
	}
	// Pion diagnostics can include addresses and temporary user names.
	logs := logging.NewDefaultLoggerFactory()
	logs.Writer = io.Discard
	authenticate := turn.LongTermTURNRESTAuthHandler(secret, logs.NewLogger("auth"))
	allowPeer := func(_ net.Addr, ip net.IP) bool { return ip.Equal(pool.ip) }
	return turn.NewServer(turn.ServerConfig{
		Realm:         realm,
		LoggerFactory: logs,
		AuthHandler: func(req *turn.RequestAttributes) (string, []byte, bool) {
			if req.Realm != realm || !strings.Contains(req.Username, ":") {
				return "", nil, false
			}
			return authenticate(req)
		},
		PacketConnConfigs: []turn.PacketConnConfig{{
			PacketConn:            &udpListener{udp, rate.NewLimiter(200, 400)},
			PermissionHandler:     allowPeer,
			RelayAddressGenerator: pool,
		}},
		ListenerConfigs: []turn.ListenerConfig{{
			Listener:              tcpListener{netutil.LimitListener(tcp, 96)},
			PermissionHandler:     allowPeer,
			RelayAddressGenerator: pool,
		}},
	})
}

// Rate limit UDP STUN responses (including unauthenticated binding requests
// and TURN challenges). Data indications and channel data use the pool cap.
type udpListener struct {
	net.PacketConn
	replies *rate.Limiter
}

func (c *udpListener) WriteTo(buf []byte, addr net.Addr) (int, error) {
	// STUN success and error responses have class bit C1 set.
	if len(buf) >= 20 && buf[0]&0xc1 == 1 && !c.replies.Allow() {
		return len(buf), nil
	}
	return c.PacketConn.WriteTo(buf, addr)
}

type tcpListener struct{ net.Listener }

func (l tcpListener) Accept() (net.Conn, error) {
	conn, err := l.Listener.Accept()
	if err != nil {
		return nil, err
	}
	return idleConn{conn}, nil
}

type idleConn struct{ net.Conn }

func (c idleConn) Read(buf []byte) (int, error) {
	if err := c.SetReadDeadline(time.Now().Add(60 * time.Second)); err != nil {
		return 0, err
	}
	return c.Conn.Read(buf)
}

func (c idleConn) Write(buf []byte) (int, error) {
	if err := c.SetWriteDeadline(time.Now().Add(10 * time.Second)); err != nil {
		return 0, err
	}
	return c.Conn.Write(buf)
}
