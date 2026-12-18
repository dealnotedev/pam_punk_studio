# Send to Phone relay

Studio prefers a direct WebRTC connection. [Signaling](../signaling.md) issues separate ten-minute TURN credentials. If a direct path fails, **both peers must reach this same relay**. Pion accepts STUN and TURN over IPv4 UDP or TCP on `turn.dealnote.dev:3478`. WebRTC encrypts the clip end to end. TURN TLS on 5349 is disabled.

The [relay pool](relay.go) delivers datagrams in memory only to another active allocation on this server. It cannot forward to arbitrary IPs or dial TCP peers. The advertised UDP ports 20000–29999 are virtual. Keep them closed at the firewall. Allow inbound IPv4 UDP and TCP 3478 only for this service. LiveKit and Caddy require no changes.

## Build and install

Run these checks from `backend/turn` with Go 1.26 or later. The race build needs a supported C compiler.

```sh
go mod verify
go vet ./...
go test -count=1 ./...
go test -race -count=1 ./...
mkdir -p ../../build
GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o ../../build/pam-turn .
sha256sum ../../build/pam-turn
```

1. As `pamdeploy`, use `~/pam-turn/` (0700), verify the staged binary's SHA-256 and install it as `~/pam-turn/pam-turn` (0700). Preserve the previous binary for rollback. Check clock synchronization and that the DNS-only A record points to the VPS.
2. Both services read `~/pam-turn/turn.env` (0600). Set `PAM_TURN_IP` to the public IPv4 address bound to the VPS and `PAM_TURN_SECRET` to a secret generated once on the server using `openssl rand -hex 32`. Write the output directly into the private file. Reuse it on upgrades. Keep secrets and temporary credentials out of commands, logs and source control.
3. Install [pam-turn.service](../deploy/pam-turn.service) in `~/.config/systemd/user/`. Run `systemctl --user daemon-reload` and `systemctl --user enable --now pam-turn.service`. Check both listeners externally before advertising them.
4. Install [the signaling drop-in](../deploy/pam-signaling-turn.conf) as `~/.config/systemd/user/pam-signaling.service.d/20-turn.conf`. Wait for pending invitations to finish, then run `systemctl --user daemon-reload` and `systemctl --user restart pam-signaling.service`. A signaling restart invalidates pending invitations.

## Verify and monitor

```sh
systemctl --user is-active pam-turn.service pam-signaling.service
ss -lntu 'sport = :3478'
journalctl --user -u pam-turn.service --since '15 minutes ago' --no-pager
```

The journal reports `active` every minute. The counters `allocations_total` and `payload_bytes_total` count allocations and bytes admitted to queues since startup. ICE can allocate even when a direct path wins. Build the [Dart sender](../../tools/phone_transfer/README.md#stage-g-with-dart) and install the browser test dependencies. Run the relay check from the repository root.

```sh
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --dart build/dart-phone.exe --relay-only build/phone-transfer/studio-demo-hevc.mp4
```

Repeat without `--relay-only` to check normal selection. For a phone check, use the sender's `--relay-only --send-file` options, disable Wi-Fi on the phone and confirm the selected relay, matching SHA-256 receipt and playback.

Limits are 48 concurrent allocations, six per user ID and ten minutes per allocation. The pool admits 8 MiB/s in aggregate with a 1 MiB burst. Each queue holds 128 datagrams of up to 1600 bytes. Excess traffic is dropped. The listener caps TCP connections at 96 and UDP STUN replies at 200/s with a burst of 400. Monitor usage because anyone can create an invitation.

## Roll back

Move only `20-turn.conf` out of the drop-in directory. Reload the user manager and restart signaling as above. Verify a fresh invitation receives no ICE servers and that a direct transfer works. Let relayed transfers finish before stopping or replacing the relay. Once `active=0`, run `systemctl --user disable --now pam-turn.service` to retire the service, or restore the prior binary and restart it before re-enabling the drop-in.
