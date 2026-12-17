package signaling

import (
	"context"
	"crypto/hmac"
	"crypto/sha1"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

type fixture struct {
	t           *testing.T
	url, origin string
	stop        context.CancelFunc
}

func serve(t *testing.T, config Config) fixture {
	t.Helper()
	return serveWithTimeouts(t, config, 0, 0)
}

func serveWithTimeouts(t *testing.T, config Config, invite, negotiation time.Duration) fixture {
	t.Helper()
	httpServer := httptest.NewUnstartedServer(nil)
	config.Origin = "http://" + httpServer.Listener.Addr().String()
	ctx, cancel := context.WithCancel(t.Context())
	handler, err := New(ctx, config)
	if err != nil {
		t.Fatal(err)
	}
	if invite > 0 {
		handler.invitationTTL = invite
	}
	if negotiation > 0 {
		handler.negotiationTTL = negotiation
	}
	httpServer.Config.Handler = handler
	httpServer.Start()
	t.Cleanup(httpServer.Close)
	t.Cleanup(cancel)
	return fixture{t, "ws" + strings.TrimPrefix(config.Origin, "http") + "/v1/transfers/connect", config.Origin, cancel}
}

type socket struct {
	t *testing.T
	*websocket.Conn
}

func (f fixture) connect(browser bool) socket {
	f.t.Helper()
	header := http.Header{}
	if browser {
		header.Set("Origin", f.origin)
	}
	conn, _, err := websocket.Dial(f.t.Context(), f.url, &websocket.DialOptions{HTTPHeader: header})
	if err != nil {
		f.t.Fatal(err)
	}
	f.t.Cleanup(func() { conn.CloseNow() })
	return socket{f.t, conn}
}

func (c socket) send(data string) {
	c.t.Helper()
	if err := c.Write(c.t.Context(), websocket.MessageText, []byte(data)); err != nil {
		c.t.Fatal(err)
	}
}

func (c socket) read(kind string) map[string]any {
	c.t.Helper()
	ctx, cancel := context.WithTimeout(c.t.Context(), 3*time.Second)
	defer cancel()
	typ, data, err := c.Read(ctx)
	var m map[string]any
	if err != nil || typ != websocket.MessageText || json.Unmarshal(data, &m) != nil || m["type"] != kind {
		c.t.Fatalf("expected %s, got %v (%v), read error %v", kind, m["type"], m["code"], err)
	}
	return m
}

func (c socket) create() string {
	c.t.Helper()
	c.send(`{"type":"create","version":1}`)
	m := c.read("created")
	ticket, _ := m["ticket"].(string)
	raw, err := base64.RawURLEncoding.DecodeString(ticket)
	if err != nil || len(raw) != 32 || m["expiresIn"] != float64(120) {
		c.t.Fatal("expected a 256-bit ticket valid for two minutes")
	}
	return ticket
}

func (c socket) join(ticket string) {
	c.t.Helper()
	c.send(`{"type":"join","version":1,"ticket":"` + ticket + `","sdp":"v=0\r\no=offer\r\n"}`)
}

func TestPair(t *testing.T) {
	f := serve(t, Config{})
	pc, phone := f.connect(false), f.connect(true)
	ticket := pc.create()
	phone.join(ticket)
	if m := pc.read("offer"); m["sdp"] != "v=0\r\no=offer\r\n" || m["ticket"] != nil {
		t.Fatal("wrong offer or leaked ticket")
	}
	pc.send(`{"type":"answer","sdp":"v=0\r\no=answer\r\n"}`)
	if phone.read("answer")["sdp"] != "v=0\r\no=answer\r\n" {
		t.Fatal("wrong answer")
	}
	phone.send(`{"type":"applied"}`)
	for _, c := range []socket{pc, phone} {
		c.read("paired")
		ctx, cancel := context.WithTimeout(t.Context(), 2*time.Second)
		_, _, err := c.Read(ctx)
		cancel()
		if websocket.CloseStatus(err) != websocket.StatusNormalClosure {
			t.Fatalf("expected normal close, got %v", err)
		}
	}
}

func (c socket) prepare(ticket string) {
	c.t.Helper()
	c.send(`{"type":"prepare","version":1,"ticket":"` + ticket + `"}`)
}

func (c socket) reject(code string) {
	c.t.Helper()
	if got := c.read("error")["code"]; got != code {
		c.t.Fatalf("error = %v, want %s", got, code)
	}
}

func TestPrepareReservesOnlyForThisBrowser(t *testing.T) {
	f := serve(t, Config{})
	pc, phone := f.connect(false), f.connect(true)
	ticket := pc.create()
	phone.prepare(ticket)
	phone.read("prepared")
	other := f.connect(true)
	other.join(ticket)
	other.reject("unavailable")
	phone.join(ticket)
	pc.read("offer")
	pc.send(`{"type":"cancel"}`)
	phone.read("cancel")
	replay := f.connect(true)
	replay.prepare(ticket)
	replay.reject("unavailable")
}

func TestReceiverPage(t *testing.T) {
	f := serve(t, Config{})
	pc := f.connect(false)
	ticket := pc.create()
	for _, path := range []string{"/receive/", "/receive/receiver.js", "/receive/receiver.css", "/receive/index.html", "/v1/config", "/v1/posts", "/healthz"} {
		r, err := http.Get(f.origin + path)
		if err != nil {
			t.Fatal(err)
		}
		r.Body.Close()
		if strings.HasPrefix(path, "/receive/") && !strings.HasSuffix(path, "index.html") {
			if r.StatusCode != 200 || r.Header.Get("Cache-Control") != "no-store" || !strings.Contains(r.Header.Get("Content-Security-Policy"), "frame-ancestors 'none'") ||
				!strings.Contains(r.Header.Get("Content-Security-Policy"), f.url) || r.Header.Get("Referrer-Policy") != "no-referrer" {
				t.Errorf("missing page or restrictions on %s, HTTP %d", path, r.StatusCode)
			}
		} else if r.StatusCode != 404 {
			t.Errorf("unexpected route %s", path)
		}
	}
	f.connect(true).join(ticket)
	pc.read("offer")
}

func TestLimitsBySource(t *testing.T) {
	f := serve(t, Config{})
	// Failed upgrades consume an attempt too, without holding a socket.
	for n := 0; n < 62; n++ {
		req, _ := http.NewRequest("GET", f.origin+"/v1/transfers/connect", nil)
		req.Header.Set("X-Pam-Client-IP", "192.0.2.3")
		req.Header.Set("X-Forwarded-For", "203.0.113.88")
		if n == 61 {
			req.Header.Set("X-Pam-Client-IP", "192.0.2.4")
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if (resp.StatusCode == 429) != (n == 60) {
			t.Fatalf("attempt %d status %d", n+1, resp.StatusCode)
		}
	}
}

func TestOriginsAndRoles(t *testing.T) {
	f := serve(t, Config{})
	for _, headers := range []http.Header{
		{"Origin": {"https://evil.invalid"}}, {"Origin": {"null"}},
		{"Origin": {f.origin, f.origin}}, {"Origin": {strings.Replace(f.origin, "http:", "https:", 1)}},
		{"Sec-Fetch-Site": {"same-origin"}},
	} {
		conn, resp, err := websocket.Dial(t.Context(), f.url, &websocket.DialOptions{HTTPHeader: headers})
		if err == nil {
			conn.CloseNow()
			t.Fatal("accepted prohibited browser request")
		}
		if resp == nil || resp.StatusCode != 403 {
			t.Fatal("expected HTTP 403")
		}
	}
	req, _ := http.NewRequest("GET", f.origin+"/receive/", nil)
	req.Host = "unexpected.example"
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 403 {
		t.Error("accepted wrong Host")
	}
	browser := f.connect(true)
	browser.send(`{"type":"create","version":1}`)
	browser.reject("protocol")
	pc := f.connect(false)
	desktop := f.connect(false)
	desktop.join(pc.create())
	desktop.reject("protocol")
}

func TestFrameValidation(t *testing.T) {
	f := serve(t, Config{})
	for _, invalid := range []string{
		`{bad json}`, `{"type":"create","version":1}{}`, `{"type":"create"}`,
		`{"type":"create","version":0}`, `{"type":"create","type":"create","version":1}`,
		`{"type":"create","version":1,"extra":null}`, `{"type":"unknown"}`, `{"type":"applied"}`,
		`{"type":"answer","sdp":"v=0"}`, `{"type":"create","version":1}` + "\xff",
	} {
		pc := f.connect(false)
		pc.send(invalid)
		pc.reject("protocol")
	}
	binary := f.connect(false)
	if err := binary.Write(t.Context(), websocket.MessageBinary, []byte(`{"type":"create","version":1}`)); err != nil {
		t.Fatal(err)
	}
	binary.reject("protocol")
	// Multiple writes form continuation frames of one otherwise valid message.
	large := f.connect(false)
	w, err := large.Writer(t.Context(), websocket.MessageText)
	if err != nil {
		t.Fatal(err)
	}
	for _, part := range []string{`{"type":"create",`, strings.Repeat(" ", 16384), strings.Repeat(" ", 16384), `"version":1}`} {
		if _, err = w.Write([]byte(part)); err != nil {
			break
		}
	}
	w.Close()
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	_, _, err = large.Read(ctx)
	if websocket.CloseStatus(err) != websocket.StatusMessageTooBig {
		t.Fatalf("oversized message: %v", err)
	}
}

func TestTemporaryCredentials(t *testing.T) {
	const secret = "a-temporary-test-key-with-at-least-32-bytes"
	f := serve(t, Config{STUNURLs: "stun:ice.example:3478", TURNURLs: "turn:ice.example:3478?transport=udp,turn:ice.example:3478?transport=tcp,turns:ice.example:5349", TURNSecret: secret})
	pc, phone := f.connect(false), f.connect(true)
	ticket := pc.create()
	phone.prepare(ticket)
	prepared := phone.read("prepared")
	phone.join(ticket)
	offer := pc.read("offer")
	names := map[string]bool{}
	for _, frame := range []map[string]any{prepared, offer} {
		data, _ := json.Marshal(frame)
		if strings.Contains(string(data), secret) {
			t.Fatal("server secret leaked")
		}
		servers := frame["iceServers"].([]any)
		if len(servers) != 2 || servers[0].(map[string]any)["credential"] != nil {
			t.Fatal("bad STUN configuration")
		}
		turn := servers[1].(map[string]any)
		name := turn["username"].(string)
		stamp, id, ok := strings.Cut(name, ":")
		expiry, err := strconv.ParseInt(stamp, 10, 64)
		ttl := time.Until(time.Unix(expiry, 0))
		if !ok || id == "" || names[name] || err != nil || ttl < 9*time.Minute || ttl > 10*time.Minute {
			t.Fatal("expected distinct expiring TURN usernames")
		}
		names[name] = true
		mac := hmac.New(sha1.New, []byte(secret))
		mac.Write([]byte(name))
		if turn["credential"] != base64.StdEncoding.EncodeToString(mac.Sum(nil)) || len(turn["urls"].([]any)) != 3 {
			t.Fatal("invalid relay credentials or transports")
		}
	}
}

func TestRejectUnsafeSettings(t *testing.T) {
	const origin = "https://example.org"
	for i, bad := range []Config{
		{}, {Origin: "https://:443"}, {Origin: "http://example.org"}, {Origin: "https://u:p@example.org"}, {Origin: origin + "/receive/"},
		{Origin: origin, STUNURLs: "https://other.example"},
		{Origin: origin, TURNURLs: "turn:relay.example"}, {Origin: origin, TURNSecret: "secret"},
		{Origin: origin, TURNURLs: "turn:secret@relay.example", TURNSecret: strings.Repeat("a", 32)},
		{Origin: origin, TURNURLs: "turns:relay.example?transport=udp", TURNSecret: strings.Repeat("a", 32)},
	} {
		if _, err := New(t.Context(), bad); err == nil {
			t.Errorf("accepted invalid configuration %d", i)
		}
	}
}

func TestExpiredWhileGathering(t *testing.T) {
	f := serveWithTimeouts(t, Config{}, 300*time.Millisecond, 0)
	pc, phone := f.connect(false), f.connect(true)
	pc.send(`{"type":"create","version":1}`)
	ticket := pc.read("created")["ticket"].(string)
	phone.prepare(ticket)
	phone.read("prepared")
	pc.reject("expired")
	phone.reject("expired")
	replay := f.connect(true)
	replay.join(ticket)
	replay.reject("unavailable")
}

func TestNegotiationDeadline(t *testing.T) {
	f := serveWithTimeouts(t, Config{}, 0, 200*time.Millisecond)
	pc, phone := f.connect(false), f.connect(true)
	phone.join(pc.create())
	pc.read("offer")
	pc.send(`{"type":"answer","sdp":"v=0\r\n"}`)
	phone.read("answer")
	pc.reject("timeout")
	phone.reject("timeout")
}

func TestPeerDisappears(t *testing.T) {
	for _, senderLeaves := range []bool{false, true} {
		f := serve(t, Config{})
		pc, phone := f.connect(false), f.connect(true)
		ticket := pc.create()
		phone.prepare(ticket)
		phone.read("prepared")
		if senderLeaves {
			pc.CloseNow()
			phone.reject("disconnected")
		} else {
			phone.join(ticket)
			pc.read("offer")
			phone.CloseNow()
			pc.reject("disconnected")
		}
		replay := f.connect(true)
		replay.join(ticket)
		replay.reject("unavailable")
	}
}

func TestTwoScansClaimOnce(t *testing.T) {
	f := serve(t, Config{})
	pc, first, second := f.connect(false), f.connect(true), f.connect(true)
	ticket := pc.create()
	first.join(ticket)
	second.join(ticket)
	pc.read("offer")
	pc.send(`{"type":"answer","sdp":"v=0\r\n"}`)
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	results := map[string]int{}
	for _, phone := range []socket{first, second} {
		_, data, err := phone.Read(ctx)
		var reply struct{ Type, Code string }
		if err != nil || json.Unmarshal(data, &reply) != nil {
			t.Fatal("missing response")
		}
		results[reply.Type+reply.Code]++
		if reply.Type == "answer" {
			phone.send(`{"type":"applied"}`)
		}
	}
	if results["errorunavailable"] != 1 || results["answer"] != 1 {
		t.Fatal("expected exactly one successful join")
	}
	pc.read("paired")
}

func TestOutOfOrderAndCancellation(t *testing.T) {
	f := serve(t, Config{})
	for _, action := range []string{"abort", "applied", "switch"} {
		pc, phone := f.connect(false), f.connect(true)
		ticket := pc.create()
		phone.prepare(ticket)
		phone.read("prepared")
		switch action {
		case "abort":
			phone.send(`{"type":"cancel"}`)
			pc.read("cancel")
			phone.read("cancel")
		case "applied":
			phone.join(ticket)
			pc.read("offer")
			phone.send(`{"type":"applied"}`)
			pc.reject("protocol")
			phone.reject("protocol")
		case "switch":
			other := f.connect(false)
			wrong := other.create()
			phone.join(wrong)
			pc.reject("unavailable")
			phone.reject("unavailable")
			legitimate := f.connect(true)
			legitimate.join(wrong)
			other.read("offer")
			other.send(`{"type":"cancel"}`)
			legitimate.read("cancel")
		}
		replay := f.connect(true)
		replay.join(ticket)
		replay.reject("unavailable")
	}
}

func TestRestartInvalidatesInvitations(t *testing.T) {
	f := serve(t, Config{})
	pc := f.connect(false)
	ticket := pc.create()
	f.stop()
	ctx, cancel := context.WithTimeout(t.Context(), 2*time.Second)
	defer cancel()
	if _, _, err := pc.Read(ctx); err == nil || ctx.Err() != nil {
		t.Fatal("socket survived server shutdown")
	}
	fresh := serve(t, Config{}).connect(true)
	fresh.prepare(ticket)
	fresh.reject("unavailable")
}
