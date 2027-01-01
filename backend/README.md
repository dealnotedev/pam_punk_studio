# Pam Punk Studio TikTok service

The service handles OAuth, Direct Post settings, upload initialization and status for **Export → TikTok**. Windows uploads the video directly to TikTok. The service never accepts a media file.

The [Send to Phone signaling process and browser receiver](signaling.md) run independently on port 18081 behind the same HTTPS proxy. They have separate configuration and deployment instructions.

## Production test

1. Verify the [hosted service](#hosted-production) uses the approved client key from **Production → Live** and the Desktop redirect URI is `http://127.0.0.1:*/callback/`. Confirm [audited mode](#direct-post-configuration) is enabled.
2. Start the current Windows release or run `flutter build windows --profile --no-pub` from the repository root and start the profile build. Both use the [Production origin](../lib/src/tiktok/client.dart) by default. Keep OAuth secrets on the server.
3. Open an original clip and choose **Export → TikTok → Connect TikTok**. Sign in and grant `user.info.basic`, `video.upload` and `video.publish` to test both actions. Check the account shown in the editor. A browser redirect alone does not confirm that the server exchanged the authorization code.
4. With a public profile, select **Direct Post**. Verify the audience starts blank and **Post to TikTok** is disabled. Open **Who can watch this video?** and check that **Everyone** is available when TikTok returns `PUBLIC_TO_EVERYONE`. Select an audience and check that the button becomes available for a valid clip. Stop here to verify the form without posting.
5. For an authorized publication test, review the preview, audience, interactions and disclosures. **Everyone** publishes publicly. Choose **Only me** for a private test. Click **Post to TikTok** once and confirm `PUBLISH_COMPLETE` and the actual audience in TikTok. If interrupted, check the status while the app is still running. After a restart, check the profile before attempting another upload.
6. To test drafts separately, choose **Draft → Send as Draft**. Confirm delivery in the editor, then open the notification in the TikTok Inbox on the phone. Editing and publishing happen in TikTok.

## Local Sandbox reference

For an isolated local test, use a developer workstation and a TikTok account listed under **Target Users**. The Sandbox launcher sets `PAM_TIKTOK_AUDITED=false`, so Direct Post requires a private account and **Only me**. Only use a Client key and Client secret from **Windows Direct Post** in Sandbox. The public Windows release connects to Production.

From the repository root with Go 1.26 or later and the [Windows build prerequisites](../README.md#build):

```powershell
flutter pub get
New-Item -ItemType Directory -Force build/tiktok | Out-Null
Push-Location backend
go build -trimpath -o ../build/tiktok/pam-tiktok.exe ./cmd/pam-tiktok
Pop-Location
flutter build windows --profile --no-pub --dart-define=PAM_TIKTOK_API=http://127.0.0.1:18080
.\tools\start_tiktok_sandbox.ps1 -Check
```

1. Close other instances of Pam Punk Studio. Double-click [start_tiktok_sandbox.cmd](../tools/start_tiktok_sandbox.cmd). Enter the Sandbox key and secret locally. The launcher masks the secret and passes it to the service process only. It never saves those two inputs or adds them to Flutter. Keep this window open.
2. Trim a short original clip. Open **Export**, choose **TikTok** under **Export profile**, then select **Connect TikTok**. Authorize the requested scopes in the browser. The desktop redirect registered in Login Kit must be `http://127.0.0.1:*/callback/` with the trailing slash.
3. Preview the selection in the editor and check the connected creator. For **Draft**, click **Send as Draft** to send only the video to the TikTok inbox. For **Direct Post**, enter an optional caption, choose **Only me**, set interactions and complete any AI or brand disclosures. Review the **Music Usage Confirmation** link. **Post to TikTok** authorizes a real post to that account. Cancelling during encoding stops either upload.
4. Follow encoding, upload and processing in the same dialog. While the app is running, reopen **Export → TikTok** and sign in with the same account if prompted. Checking status never starts another upload. After a restart or if the result is uncertain, check TikTok before posting again.
5. **Disconnect** revokes access and deletes that account's database records upon success. Closing the editor ends the local service and discards the desktop session. It does not retract uploads.

The launcher uses Windows DPAPI for a random database encryption key in `%LOCALAPPDATA%\Pam Punk Studio\TikTok Sandbox`. Never ship the local service, credentials, keys or database with the desktop release. Use an HTTPS service for all distributed builds.

## Drafts and direct posts

A session requires `user.info.basic` and at least one of the two sharing permissions. The service records both grants in encrypted credentials at login and refresh. Existing sessions with `video.publish` can use the expanded audiences without reconnecting. To grant a missing permission, disconnect and sign in again.

| Action | Required scope | Behavior |
| --- | --- | --- |
| `POST /v1/posts/drafts` | `video.upload` | Accepts only `attempt_id`, `consent: true`, `video_size` and `duration_ms`. Rejects `post_info`. Sends only `source_info` to [TikTok's inbox endpoint](https://developers.tiktok.com/docs/en/content-posting-api-reference-upload-video). |
| `GET /v1/creator` and `POST /v1/posts` | `video.publish` | Retrieves creator settings and checks the audience, account, disclosures and duration before starting a direct post. |

An unavailable permission returns HTTP 403 with `upload_scope_required` or `publish_scope_required`. The other action stays available. Both actions share an attempt ID namespace per account, progress reports and `GET /v1/posts/{attempt}`. A duplicate attempt returns HTTP 409.

TikTok sends the creator a notification when it reports `SEND_TO_USER_INBOX`. Desktop stops polling there. The service leaves the attempt open because a later check can return `PUBLISH_COMPLETE` after the creator posts. TikTok allows [up to five pending drafts in any 24 hours](https://developers.tiktok.com/docs/en/content-posting-api-get-started-upload-content). When TikTok reports `spam_risk_too_many_pending_share`, post or discard pending drafts in TikTok before retrying.

### Video transfers

Deploy the service first, then distribute the desktop update. The service selects the chunk size, forwards TikTok's optional `uploaded_bytes` and accepts [upload diagnostics](#upload-diagnostics). This update requires no database migration. During rollout, the desktop honors the service's negotiated chunk size and can continue without diagnostic reports.

The service checks the creator's duration limit for direct posts. Drafts can be [up to 10 minutes long](https://developers.tiktok.com/docs/en/content-posting-api-media-requirements) so the creator can trim them on the phone. Both paths accept metadata for files up to 4,000,000,000 bytes. The service returns the signed upload URL and the same `chunk_size` used for initialization. Windows sends a single PUT for files up to 16 MiB. Larger files use sequential 8 MiB chunks, with any remainder added to the last PUT. For example, a 21 MiB file uses an 8 MiB PUT followed by a 13 MiB PUT. See TikTok's [Media Transfer Guide](https://developers.tiktok.com/docs/en/content-posting-api-media-transfer-guide).

Each [PUT](../lib/src/tiktok/upload_chunk.dart) allows 12 seconds to connect, 45 seconds without byte progress and 30 seconds to receive response headers after sending the body. All attempts share a one-hour upload window. The [desktop transport](../lib/src/tiktok/client_transport.dart) can retry the same range after 2, 5 and 10 seconds within that window.

- HTTP 5xx permits retrying the same range. HTTP 206 acknowledges an intermediate chunk and HTTP 201 acknowledges the final chunk.
- After a network interruption, timeout or HTTP 416, check TikTok's byte count. An exact match at the start of the range can allow a retry. A match at the end of an intermediate range allows the next chunk. A missing count or a partial range gives no safe retry point.
- If the final body may have reached TikTok and the response was lost, do not replay it. Check the post status. Only `PUBLISH_COMPLETE` confirms publication.

### Desktop compatibility

Clients that limit their own polling send `X-Pam-Status-Mode: bounded` on `GET /v1/posts/{attempt}`. They receive TikTok's status and optional byte count for retry decisions and manual checks. Earlier services ignore this header.

Versions 1.5.1 and 1.5.2 omit the header and poll every `PROCESSING_UPLOAD` indefinitely. For these clients the service applies the following rules to fresh TikTok responses. Age is measured from reservation. The extra minute allows for the delay between reservation and URL issuance.

| Attempt age | TikTok reports zero bytes | Byte count missing, invalid or positive |
| --- | --- | --- |
| Under two minutes | Continue polling | Continue polling |
| Two to 61 minutes | Pause with HTTP 409 and `status_expired` | Continue polling |
| At least 61 minutes | Release the expired upload with `FAILED` and `upload_expired` | Pause with HTTP 409 and `status_expired` |

The 409 response keeps the attempt available for a manual check and shows the existing warning to check TikTok before posting again. These compatibility responses are never saved as TikTok outcomes. A later check still retrieves a final result. The service cannot interrupt a local PUT while a legacy client is waiting for it to finish.

### Upload diagnostics

The service writes structured `tiktok_upload` events. Group events by the pseudonymous `attempt` value and use `observed_at` (UTC) to measure time between observations. For the hosted systemd unit, inspect recent events with `journalctl --user -u pam-tiktok.service --since "30 minutes ago" -g tiktok_upload`.

| Event | What it records |
| --- | --- |
| `init` | `video_size`, `chunk_size` in bytes and `chunk_count` before contacting TikTok |
| `progress`, `retry`, `completed`, `interrupted` | Desktop reports with cumulative `retries`, plus `confirmed_bytes`, PUT `http_status` and `transport_error` when available |
| `status` | Publication `status`, optional `uploaded_bytes` and `fail_reason` |
| `creator_error`, `init_error`, `status_error` | Service error code in `error` and the upstream `http_status` when available |

The authenticated [`POST /v1/posts/{attempt}/progress`](internal/service/diagnostics.go) endpoint accepts reports for that account's initialized uploads. The desktop sends routine progress at most once every 10 seconds, with a 5-second request timeout. These reports are best effort and can arrive out of order. A `completed` report marks the transfer only. Compare `uploaded_bytes` with `video_size` to distinguish partial receipt from processing. A missing value means unknown.

The events omit tokens, raw account, attempt and publication IDs, signed URLs, video and captions. Keep request paths out of proxy logs because they contain raw attempt IDs. Diagnostic events follow the host's system journal retention policy, separate from the 48-hour SQLite attempt lifetime.

## Service configuration

| Setting | Purpose |
| --- | --- |
| `TIKTOK_CLIENT_KEY` | Client identifier returned to the desktop during sign-in |
| `TIKTOK_CLIENT_SECRET` | Server-side OAuth secret |
| `PAM_STORAGE_KEY` | Independent, persistent 32-byte random encryption key encoded with standard base64 |
| `PAM_TIKTOK_AUDITED` | Unset, empty or `false` restricts direct posts to `SELF_ONLY` on private accounts. Drafts are unaffected. Use the exact value `true` only for a production client that has passed the Direct Post audit. Other values stop startup. |

Use different keys, directories and databases for each environment. Run one process per database. The service listens exclusively on IPv4 loopback, by default on port 18080. It expects the exact loopback Host header. `-check` uses temporary state and a disabled provider to exercise startup and shutdown. It never calls TikTok.

The service keeps a single active session per creator, with a 24-hour lifetime. Reconnecting replaces the session. SQLite stores a keyed account identifier, a session digest, AES-GCM encrypted credentials and attempt metadata for status recovery. An attempt ID is unique per account. Attempts expire after 48 hours. Cleanup runs at startup and hourly. The caption, signed URL, authorization code, raw account ID and video bytes are never written to the database. Keep proxy request bodies, authorization headers and response bodies out of logs.

For HTTPS deployments, Windows Credential Manager stores the opaque desktop session, pseudonymous account ID and expiry separately for each API origin. The client checks saved sessions on reuse and removes expired or rejected sessions. A successful **Disconnect** clears the saved session and pending attempt reference. Temporary network failures allow retry. The HTTP loopback launcher and non-Windows clients keep sessions in memory only, as does the Windows client if credential storage fails. All desktop clients keep pending attempt IDs only in memory and forget them on exit. TikTok access and refresh tokens stay on the service.

## Hosted Production

Use a fresh database directory, a new storage key and the OAuth credentials for **Production → Live**. Do not copy test sessions or attempts into Production. When replacing an earlier installation, stop the API before moving its data. Preserve the Caddy configuration and TLS state.

The [Windows release script](../tools/build_release.ps1) and ordinary Flutter builds use the [desktop client's default origin](../lib/src/tiktok/client.dart), `https://dealnote.dev`. Override it with `--dart-define=PAM_TIKTOK_API=https://<host>` or use [HTTP loopback with an explicit port](#local-sandbox-reference) for local tests. An empty override (`--dart-define=PAM_TIKTOK_API=`) disables TikTok export. Windows sessions are scoped to the exact origin. Users moving from a build that used the IP address sign in again. The desktop client never forwards the old token to a different origin.

Point the Cloudflare A record for `dealnote.dev` directly at the server's public IPv4 address using **DNS only**. The Go server runs as `pamdeploy` on loopback. [Caddy](deploy/Caddyfile) terminates TLS on TCP 443 and uses TLS-ALPN-01 for both the domain certificate and the [short-lived IP certificate](https://letsencrypt.org/2026/01/15/6day-and-ip-general-availability) for older builds. Keep TCP 443 reachable directly for renewals and preserve the private TLS state. Only the domain serves the receiver and WSS. Keep ports 18080 and 18081 private.

### Direct Post configuration

TikTok approved the Pam Punk Studio production client for Direct Post. As `pamdeploy`, set `PAM_TIKTOK_AUDITED=true` in `~/pam-tiktok/backend.env` for that client. Preserve the existing `PAM_STORAGE_KEY` and OAuth credentials. Leave the flag off in Sandbox. To apply a change, restart only the API and check its latest startup entry.

```sh
systemctl --user restart pam-tiktok.service
systemctl --user is-active pam-tiktok.service
journalctl --user -u pam-tiktok.service _PID="$(systemctl --user show pam-tiktok.service --value -p MainPID)" -o cat --no-pager | grep -F 'audited='
```

Expect `active`, a fresh `audited=true` entry and HTTP 200 from `https://dealnote.dev/readyz`. Reopen **Export → TikTok** to reload permissions. To restore private-only posting, set the flag to `false` and repeat the restart and checks, expecting `audited=false`.

For a session with `video.publish`, `GET /v1/creator` returns the server's `audited` boolean alongside TikTok's `privacy_level_options`. If the private-account warning persists, verify the production client key and check that the API returns `"audited": true`. Older services missing this field keep the desktop in private-only mode. An individual account can still have limited [audience options](https://developers.tiktok.com/docs/en/content-posting-api-reference-query-creator-info).

`POST /v1/posts` rejects client-supplied audit flags, rechecks the selected audience and interaction settings against TikTok, and never substitutes a different audience. Third-party promotions require `PUBLIC_TO_EVERYONE` or `MUTUAL_FOLLOW_FRIENDS`. Both commercial flags can be set together.

### First installation

1. From `backend/`, build with `GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o pam-tiktok ./cmd/pam-tiktok` in a POSIX shell. Copy the executable, [Caddyfile](deploy/Caddyfile) and [configure-oauth.sh](deploy/configure-oauth.sh) to `~/pam-tiktok/`. Verify checksums. Use mode 0700 on the directory and executables and 0600 on configuration files. Run `./pam-tiktok -check` before starting the service.
2. Install the [API](deploy/pam-tiktok.service) and [HTTPS](deploy/pam-tiktok-https.service) user units in `~/.config/systemd/user/`. Ensure `loginctl show-user pamdeploy -p Linger` shows `yes` so the services survive logout and start at boot.
3. Have the administrator install the official, checksum-verified Caddy binary in `/usr/local/bin/pam-tiktok-caddy`, owner `root:pamdeploy`, mode 0750, capability `cap_net_bind_service=+ep`. Reapply the file capability after upgrading that binary. The proxy needs neither sudo nor Docker membership. The deployed configuration was tested with Caddy 2.11.9.
4. Inside the private service directory, write only `PAM_PUBLIC_IP=<public IPv4>` in `proxy.env`. Generate the storage key once for a fresh installation with `(umask 077 && set -C && printf 'PAM_STORAGE_KEY=%s\n' "$(openssl rand -base64 32)" > backend.env)`. Keep this file separate from the database backup. Do not overwrite the key when updating the service.
5. Run `systemd-analyze --user verify ~/.config/systemd/user/pam-tiktok*.service`, `systemctl --user daemon-reload` and `systemctl --user enable --now pam-tiktok.service`. Until credentials are installed, `-wait-config` allows liveness checks but keeps the API unavailable.
6. As `pamdeploy`, run `~/pam-tiktok/configure-oauth.sh` on a private terminal, or run [the Windows helper](../tools/configure_tiktok_host.ps1) with `-Server` and `-HostPublicKey` (the independently verified base64 portion of the host's Ed25519 public key). Its `-Check` mode only checks the SSH connection and service. The helper passes two lines over SSH stdin. The server creates a private `oauth.env` once and restarts only the API service. It refuses to overwrite existing credentials. For rotation, update the two TikTok values using a private editor, preserve permissions and restart the API. Never include credentials in history, logs, the repository or the app.
7. Run `systemctl --user enable --now pam-tiktok-https.service`. Apply the [Direct Post configuration](#direct-post-configuration) for the approved client and run the [Production test](#production-test). The registered OAuth redirect URI remains on loopback.

### Operations

- `GET /healthz` returns 200 when the process is running. `GET /readyz` returns 200 when the database is reachable and credentials are loaded. Readiness cannot prove TikTok accepted the credentials. Complete an interactive [Production sign-in](#production-test) to verify that.
- `GET /v1/config` returns only the public client key. Requests without a session to `GET /v1/creator`, `POST /v1/posts` and `POST /v1/posts/drafts` should return 401. The service blocks browser access to the desktop API and requests with query parameters. The proxy replaces the client IP header, rejects large bodies, and does not record access logs. The service stores rate-limit counters for one minute in memory.
- Check `systemctl --user is-active pam-tiktok.service pam-tiktok-https.service` and `systemctl --user is-enabled pam-tiktok.service pam-tiktok-https.service`.
- Verify the domain certificate with `openssl s_client -connect dealnote.dev:443 -servername dealnote.dev -verify_hostname dealnote.dev -verify_return_error </dev/null | openssl x509 -noout -dates -issuer`. For older builds, also check `openssl s_client -connect "$PAM_PUBLIC_IP:443" -verify_ip "$PAM_PUBLIC_IP" -verify_return_error </dev/null | openssl x509 -noout -dates -issuer`. Caddy manages renewal automatically. Confirm both expiration dates advance before the respective certificates expire.
- For updates, upload a new binary under a temporary name, verify its checksum, run `-check -port 18087` and atomically replace the executable. Preserve the previous binary until readiness and authorization checks pass. Restart only `pam-tiktok.service` and restore the previous executable if checks fail. To disable the deployment, stop the HTTPS unit before the API with `systemctl --user disable --now pam-tiktok-https.service pam-tiktok.service`.

## Local verification

Run from `backend/`. The optional desktop contract test runs in both private-only and audited modes. It starts a temporary HTTP server, launches Flutter against the actual handlers and SQLite, and replaces only the external TikTok endpoints with test doubles.

```powershell
go mod verify
go test -count=1 ./...
go vet ./...
$env:PAM_TEST_DESKTOP = '1'
go test -count=1 -timeout 3m -run TestDesktopContract ./internal/service
Remove-Item Env:PAM_TEST_DESKTOP
```

Run `flutter test --no-pub test/upload_chunk_test.dart test/tiktok_client_test.dart test/tiktok_post_panel_test.dart test/export_result_sheet_test.dart` from the project root. To test Windows Credential Manager, run `flutter test --no-pub --dart-define=PAM_TEST_WINDOWS_VAULT=true test/windows_tiktok_session_store_test.dart`. This opt-in test creates and deletes a synthetic entry for a unique `.invalid` origin. See the [release checklist](../docs/tiktok-direct-post.md#5-verify-and-release) for production checks.
