package main

import (
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"sync"
	"sync/atomic"
	"time"

	qrcode "github.com/skip2/go-qrcode"
)

type qrDisplay struct {
	server *http.Server
	start  chan struct{}
	code   atomic.Pointer[qrCode]
}

type qrCode struct {
	png      []byte
	deadline time.Time
}

func (d *qrDisplay) show(invitation string, deadline time.Time) error {
	png, err := qrcode.Encode(invitation, qrcode.Medium, -8)
	if err != nil {
		return errors.New("could not encode invitation")
	}
	d.code.Store(&qrCode{png, deadline})
	return nil
}

// The page starts without a ticket. Only a local button press can request one.
func newQRDisplay(status io.Writer) (*qrDisplay, error) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return nil, errors.New("could not display local QR code")
	}
	host := listener.Addr().String()
	server := &http.Server{ReadTimeout: 5 * time.Second, WriteTimeout: 5 * time.Second, IdleTimeout: 5 * time.Second,
		ErrorLog: log.New(io.Discard, "", 0)}
	display := &qrDisplay{server: server, start: make(chan struct{})}
	begin := sync.OnceFunc(func() { close(display.start) })
	server.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Cache-Control", "no-store")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Cross-Origin-Resource-Policy", "same-origin")
		h.Set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; script-src 'self'; img-src 'self'; connect-src 'self'; style-src 'unsafe-inline'")
		site := r.Header.Get("Sec-Fetch-Site")
		if r.Host != host || (site != "" && site != "none" && site != "same-origin") || r.URL.RawQuery != "" {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		if r.Method == "POST" && r.URL.Path == "/start" && r.Header.Get("X-Show-QR") == "1" {
			begin()
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if r.Method != "GET" {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		code := display.code.Load()
		switch r.URL.Path {
		case "/":
			h.Set("Content-Type", "text/html; charset=utf-8")
			io.WriteString(w, qrPage)
		case "/code.png":
			if code == nil || !time.Now().Before(code.deadline) {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			h.Set("Content-Type", "image/png")
			w.Write(code.png)
		case "/wait.js":
			h.Set("Content-Type", "text/javascript")
			io.WriteString(w, qrWait)
		case "/waiting":
			if code == nil {
				w.WriteHeader(http.StatusAccepted)
				return
			}
			seconds := max(0, (time.Until(code.deadline).Milliseconds()+999)/1000)
			h.Set("X-Seconds-Left", fmt.Sprint(seconds))
			w.WriteHeader(http.StatusNoContent)
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	})
	go server.Serve(listener)
	fmt.Fprintf(status, "Open http://%s/ on this PC to display the private QR code. Press Ctrl+C to cancel.\n", host)
	return display, nil
}

const qrPage = `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<title>Send to Phone | Pam Punk Studio</title>
<style>
body { background: #121027; color: #fff; font: 18px system-ui; margin: 4vh auto; padding: 0 1rem; max-width: 28rem; text-align: center }
h1 { color: #dcfc54; margin: 0 } img { max-width: 90vw; max-height: 54vh; image-rendering: pixelated }
button { cursor: pointer; background: #dcfc54; color: #121027; padding: 14px 32px; font: inherit; font-weight: 700; border: none; clip-path: polygon(0 0, calc(100% - 12px) 0, 100% 12px, 100% 100%, 12px 100%, 0 calc(100% - 12px)) }
button:focus-visible { box-shadow: inset 0 0 0 4px #ab8bff }
#remaining { color: #56e6ff; font-variant-numeric: tabular-nums; font-weight: bold }
small { color: #bcbdd7 }
</style></head><body>
<h1>Send to Phone</h1>
<p id="hint">Get your phone ready. You’ll have two minutes to scan the code.</p>
<button id="start">Show QR code</button>
<img hidden alt="Private QR code to receive one clip">
<p id="remaining"></p>
<small>Keep this code private. Anyone who scans it first can receive your clip.</small>
<script src="/wait.js"></script></body></html>`

const qrWait = `const start = document.querySelector('#start');
const image = document.querySelector('img');
const hint = document.querySelector('#hint');
start.onclick = async () => {
  start.disabled = true;
  try {
    const response = await fetch('/start', {method: 'POST', headers: {'X-Show-QR': '1'}});
    if (response.status !== 204) throw Error();
    start.hidden = true;
    hint.textContent = 'Creating your private code…';
    check();
  } catch {
    document.body.textContent = 'Sender unavailable. Start the sender again on this PC.';
  }
};
async function check() {
  try {
    const response = await fetch('/waiting', {signal: AbortSignal.timeout(2000)});
    if (response.status === 202) return setTimeout(check, 250);
    const left = Number(response.headers.get('X-Seconds-Left'));
    if (response.status === 204 && left > 0) {
      if (image.hidden) {
        image.src = '/code.png';
        image.hidden = false;
        hint.textContent = 'Scan with your phone’s camera, then tap Receive clip.';
      }
      const clock = Math.floor(left / 60) + ':' + String(left % 60).padStart(2, '0');
      document.querySelector('#remaining').textContent = 'Code expires in ' + clock;
      return setTimeout(check, 500);
    }
  } catch {}
  document.body.textContent = 'Invitation closed. Check the sender for the transfer result.';
}`
