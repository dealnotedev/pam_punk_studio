# Send to Phone signaling

[The Go command](cmd/pam-signaling/main.go) serves [the receiver](internal/signaling/web/) and pairs a sender with a single browser. Its binary embeds all three assets. It has no database, TikTok client, session cookies, file endpoint or dependency on Pion. A process restart invalidates pending invitations. The WebRTC channel carries all file bytes, checksums and receipts after pairing.

## Run and verify

From `backend/` with Go 1.26 or later, use a C compiler for the race build.

```sh
go mod verify
go vet ./...
go test -count=1 ./...
go test -race -count=1 ./...
go run ./cmd/pam-signaling -origin http://127.0.0.1:18081
```

Use [the two-browser test](../tools/phone_transfer/README.md) for a complete transfer. It can start an isolated binary or use a deployed HTTPS origin. Visiting `/receive/` without a valid fragment shows instructions for obtaining a new invitation. No socket opens until the user taps **Receive clip**.

## Configuration

The listener defaults to `127.0.0.1:18081`. The `-listen` flag accepts an IPv4 loopback address of `127.0.0.1` and a nonzero port. The public origin also sets the expected Host, browser Origin and the allowed WebSocket URL in the Content Security Policy.

| Setting | Purpose |
| --- | --- |
| `PAM_TRANSFER_ORIGIN` | Required canonical HTTPS origin, without a path or trailing slash. Use `-origin` to override. HTTP works only on `127.0.0.1` for development. |
| `PAM_STUN_URLS` | Optional comma-separated STUN URLs, for example `stun:ice.example.org:3478`. |
| `PAM_TURN_URLS` | Optional comma-separated relay URLs, for example `turn:ice.example.org:3478?transport=udp,turn:ice.example.org:3478?transport=tcp,turns:ice.example.org:5349`. |
| `PAM_TURN_SECRET` | Required only with TURN URLs. Use the same high-entropy shared secret as the relay, at least 32 bytes. Keep it out of flags, clients, logs and version control. |

Leaving both lists empty and the secret unset enables host candidates only. Production uses the [restricted Pion relay](turn/README.md) on `turn.dealnote.dev:3478` over IPv4 UDP and TCP. The [signaling drop-in](deploy/pam-signaling-turn.conf) configures the ICE URLs and loads the relay's private environment file. After ticket verification, signaling issues distinct ten-minute TURN REST credentials. Keep server clocks synchronized. Both peers need an allocation on this relay for a relayed transfer. Anonymous clients can create invitations, so monitor aggregate usage before expanding access.

## Signaling version 1

Connect to `wss://dealnote.dev/v1/transfers/connect` in production. Set `PAM_TRANSFER_ORIGIN=https://dealnote.dev` in the service environment. A desktop connection omits Origin. The browser must supply the exact configured Origin. Each row represents one UTF-8 JSON text message. The two peers use separate connections. SDP strings contain a complete description including candidates.

| Sender | Frame |
| --- | --- |
| Desktop | `{"type":"create","version":1}` |
| Server to desktop | `{"type":"created","ticket":"<43 base64url characters>","expiresIn":120}` |
| Browser after a tap | `{"type":"prepare","version":1,"ticket":"<ticket>"}` |
| Server to browser | `{"type":"prepared","iceServers":[]}` |
| Browser after gathering | `{"type":"join","version":1,"ticket":"<ticket>","sdp":"<offer>"}` |
| Server to desktop | `{"type":"offer","sdp":"<offer>","iceServers":[]}` |
| Desktop after gathering | `{"type":"answer","sdp":"<answer>"}` |
| Server to browser | `{"type":"answer","sdp":"<answer>"}` |
| Browser after applying the answer | `{"type":"applied"}` |
| Server to both | `{"type":"paired"}` followed by a normal close |

The desktop constructs `<origin>/receive/#<ticket>` locally. The browser removes the fragment from history. Only a ticket digest is kept for lookup. The first valid `prepare` reserves the invitation for that socket during gathering without extending its lifetime. A receiver that already has its network configuration may send `join` directly. The server consumes the ticket at `join` and starts a separate 30-second deadline. An omitted `iceServers` field means an empty list. The receiver opens negotiated channel `transfer` with ID 0 and follows [the file protocol](../docs/send-to-phone-implementation-plan.md#5-file-protocol-and-receiver).

Either peer may send `{"type":"cancel"}` during pairing. Both receive `cancel`. A failure can return `{"type":"error","code":"unavailable"}`. Codes include `expired`, `unavailable`, `protocol`, `timeout`, `disconnected` and `busy`. A transport failure can close the socket without a reply. A retry needs a new ticket and sockets. A completed pairing confirms only that the answer was applied. Only the verified DataChannel receipt confirms delivery.

The server caps reassembled messages at 32 KiB and queues at most six replies per socket. It allows ten seconds for the first message, pings every twenty seconds and limits writes and ping waits to five seconds. The global limits are 512 sockets and 256 invitations including negotiations. A source IP may open 16 concurrent sockets and attempt 60 upgrades per one-minute window. Caddy must overwrite `X-Pam-Client-IP`. Journal events aggregate counts and summed elapsed milliseconds per stage and reason each minute. Keep proxy access and error logs disabled.

### Optional receiver diagnostics

The [diagnostic CLI](../tools/phone_transfer/README.md#receiver-statistics) uses `{"type":"createStats","version":1}` and adds `.stats` after the ticket in the URL fragment. The page strips this suffix and explains the diagnostic before the user taps **Receive clip**. The ticket and negotiation are otherwise unchanged. After `applied`, only these sessions get `{"type":"paired","stats":true}` and keep the two sockets open for up to 60 seconds. Both the fragment and the server flag are required for the page to report.

The phone can send up to 48 frames of the form `{"type":"stats","sample":{"ms":1000,"clipBytes":0}}`. The server validates the [numeric field list](internal/signaling/socket.go) and forwards only nonnegative integers up to 2,147,483,647 to the paired sender. A slow reader may miss samples. The service never logs samples or persists reports. A disconnected diagnostics socket after pairing does not stop the transfer. Ordinary Studio sessions still close both sockets at `paired`.

## Installation and rollback

1. Build from `backend/` with `GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o pam-signaling ./cmd/pam-signaling`. Check the binary with `go version -m pam-signaling` and verify SHA-256 after copying.
2. Create `~/pam-signaling/` with mode 0700. Install the binary there with mode 0700 and its own `signaling.env` with mode 0600. Set `PAM_TRANSFER_ORIGIN` to the HTTPS origin configured in the [existing proxy](README.md#hosted-production). Keep OAuth and database settings in the TikTok service only.
3. Install [pam-signaling.service](deploy/pam-signaling.service) under `~/.config/systemd/user/`. Run `systemd-analyze --user verify ~/.config/systemd/user/pam-signaling.service`, `systemctl --user daemon-reload` and `systemctl --user enable --now pam-signaling.service`. Check `/receive/` on loopback with the public Host header.
4. Back up the current Caddyfile. Verify the [candidate](deploy/Caddyfile) with the running proxy's environment and `pam-tiktok-caddy validate --adapter caddyfile --config <candidate>`. Replace the config atomically. The existing proxy starts with `caddy run --config` and has its admin endpoint disabled. Use [SIGUSR1](https://caddyserver.com/docs/command-line#signals) with `systemctl --user kill --signal=SIGUSR1 pam-tiktok-https.service` to reload that file.
5. Confirm HTTPS serves exactly the three receiver assets. Run the deployed browser test. Verify `/readyz` still returns 200 and `/v1/config` with a browser Origin returns 403. Inspect `systemctl --user is-active pam-signaling.service pam-tiktok.service pam-tiktok-https.service`. Keep the private listener off the public network.
6. For a binary update, keep the previous binary and environment, switch the binary atomically and restart only `pam-signaling.service`. Restore the previous pair and restart this unit if checks fail. To remove the routes, restore the backed-up Caddyfile after checking for unrelated edits, reload as above, verify TikTok readiness and disable the signaling unit. Active WebRTC transfers no longer depend on the proxy.
