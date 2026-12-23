# TikTok drafts and Direct Post for Pam Punk Studio

TikTok approved Pam Punk Studio for Production on December 14, 2026. The [Production service](../backend/README.md#hosted-production) supports private posting in the Windows release starting with 1.5.1. Draft uploads in this source tree need the updated service and desktop app. TikTok is reviewing the separate Direct Post audit application. Keep private-only enforcement on direct posts until approval.

A creator previews the selection, opens **Export → TikTok** and checks the account. The selected action authorizes a single upload. The app encodes locally, checks the MP4 and streams it directly to TikTok.

| Mode | Desktop action | What happens next |
| --- | --- | --- |
| **Draft** | **Send as Draft** uploads the video from a public or private account. | Open the notification in TikTok’s **Inbox** on your phone. Edit the clip, add the caption, choose who can see it and publish in TikTok. |
| **Direct Post** | **Post to TikTok** submits the video and confirmed post settings. | TikTok processes and publishes the post with the selected audience. Until the audit passes, this action requires a private profile and **Only me**. |

### Caption emoji

Choose **Insert emoji** beside the caption counter. Each pick replaces the selection or inserts at the caret. The palette stays open for repeated picks. Search by English name or keyword, including gaming terms such as `gg` and `clutch`. Use the arrow keys to navigate results, Enter to insert and Esc to return to the caption. **More categories** opens the rest of the catalog.

The app remembers the last eight distinct picks locally. The caption and search query stay out of saved preferences. Each emoji counts toward the existing 2,200 UTF-16 code unit limit. If the caption exceeds the limit, the full draft remains editable.

The [offline catalog](../assets/emoji/catalog.json) uses [Unicode Emoji 18.0](https://www.unicode.org/Public/18.0.0/emoji/emoji-test.txt) and [CLDR 49 English annotations](https://github.com/unicode-org/cldr-json/tree/49.0.0). Run `python tools/generate_emoji_catalog.py` to reproduce it. The Windows build bundles [Noto Color Emoji 2D](https://github.com/googlefonts/noto-emoji/tree/v2026-09-24-unicode18_0/2D/fonts) for the picker and caption. Update the data and font together when upgrading Unicode.

### Video format

In either editor, click a frame icon near the trim controls to apply the format immediately. Hover over an icon to see its name. For a vertical post, choose **Portrait · 9:16**. Click the highlighted portrait icon again to [reposition the crop](../README.md#crop-the-video), then click the same icon once more to apply the new position. **Original** restores the full frame. Both export profiles use the framing shown in the preview while this clip is open.

For both **Draft** and **Direct Post**, the [TikTok export plan](../lib/src/export/encoding_plan.dart) preserves the selected aspect ratio and caps the short edge at 1080 pixels and the long edge at 1920. The app only enlarges a crop to meet TikTok’s 360-pixel minimum. If scaling an ultrawide recording to 1920 pixels wide would leave it under 360 pixels tall, choose a crop to export it.

| Format | Framing | TikTok output from 3840 × 2160 |
| --- | --- | --- |
| Original | Full frame | 1920 × 1080 |
| 1:1 | Square | 1080 × 1080 |
| 16:9 | Landscape | 1920 × 1080 |
| 9:16 | Portrait | 1080 × 1920 |

The editor uses the largest even rectangle of the selected ratio in display coordinates. In the portrait example, the encoder crops to 1206 × 2144 before scaling to 1080 × 1920. It separates NV12 chroma into planar YUV before cropping so an odd horizontal offset such as 1317 preserves the U and V channels. The same filter runs in Fast and Quality, including after a GPU fallback.

## Implementation map

| Area | Behavior |
| --- | --- |
| Export | The [export drawer](../lib/src/export/export_drawer.dart) shares the speed preference across profiles. Each profile has its own resolution and bitrate budget. The [progress dialog](../lib/src/export/export_result_sheet.dart) shows a local preview for Discord and upload status for TikTok. |
| Sign-in | [Desktop Login Kit](../lib/src/tiktok/desktop_login.dart) opens the browser and verifies the callback. [The service](../backend/internal/service/api.go) exchanges the grant and returns an opaque session. |
| Consent | Creators preview the trim in the [editor](../lib/src/editor/editor.dart) and confirm the [destination](../lib/src/tiktok/post_form.dart) before encoding. The [posting panel](../lib/src/tiktok/post_panel.dart) checks the account and [validates the MP4](../lib/src/tiktok/post_clip.dart) before upload. |
| Upload | [The desktop client](../lib/src/tiktok/client.dart) creates an attempt ID before initialization and keeps it only in memory. [The upload transport](../lib/src/tiktok/client_transport.dart) streams the file directly to TikTok. [The server](../backend/internal/service/posts.go) verifies post settings for Direct Post, reserves each attempt and fetches status on demand. |
| Recovery | While the app is running, reopen **Export → TikTok** with the same account to see transfer progress or check delivery. Restarting the app clears the attempt ID even if Windows restores the sign-in session. After a restart or an expired status, check the Inbox for a draft or the profile for a direct post before retrying. |

## 1. Establish access and prepare for review

- [x] **Developer Portal.** Registered Pam Punk Studio under Individual. Saved the Desktop platform, Photo & Video category, a 1024 × 1024 PNG made from the [app icon](../windows/runner/resources/app_icon.svg), Login Kit and Content Posting API in the **Windows Direct Post** Sandbox. Direct Post is enabled. The portal includes `video.upload` by default for the separate inbox flow. [Registration](https://developers.tiktok.com/docs/en/getting-started-create-an-app) · [Scopes](https://developers.tiktok.com/docs/en/scopes-overview) · [Direct Post setup](https://developers.tiktok.com/docs/en/content-posting-api-get-started)
- [x] **Sandbox.** Registered `http://127.0.0.1:*/callback/` under Login Kit → Desktop and confirmed one account under Target Users. Keep Sandbox credentials separate from production. Sandbox supports up to ten target accounts and excludes public videos. [Sandbox setup](https://developers.tiktok.com/docs/en/add-a-sandbox)
- [x] **Public website.** The [Windows app site](https://dealnotedev.github.io/pam_punk_studio/) links to the [Direct Post walkthrough](https://dealnotedev.github.io/pam_punk_studio/tiktok/), [Privacy Policy](https://dealnotedev.github.io/pam_punk_studio/privacy/) and [Terms of Service](https://dealnotedev.github.io/pam_punk_studio/terms/). The walkthrough explains private posting in the Windows release. TikTok verified the project URL prefix. Keep the public verification file in [site/](../site/README.md) on future deployments. [URL verification](https://developers.tiktok.com/docs/en/getting-started-create-an-app)
- [x] **Test account.** The [creator response](https://developers.tiktok.com/docs/en/content-posting-api-reference-query-creator-info) can include `SELF_ONLY` for either profile type. If it includes `PUBLIC_TO_EVERYONE` before audit approval, disable **Post to TikTok** and explain why next to the button. Keep the export panel and **Send as Draft** available. If privacy changes while composing, the [init error](https://developers.tiktok.com/docs/en/content-posting-api-reference-direct-post) `unaudited_client_can_only_post_to_private_accounts` stops that direct post.
- [x] **Production configuration.** The live Desktop app has Login Kit and Content Posting API with Direct Post enabled. The configured redirect URI is `http://127.0.0.1:*/callback/`. Production → Live lists `user.info.basic`, `video.publish` and `video.upload`. The original Windows integration requested only the first two at sign-in.
- [x] **Intended use.** The audit application describes the public Windows editor, the workflow for sharing original gameplay highlights and the observed daily publishing audience. [Content Sharing Guidelines](https://developers.tiktok.com/docs/en/content-sharing-guidelines)

**Draft limits.** Upload up to [10 minutes](https://developers.tiktok.com/docs/en/content-posting-api-media-requirements) even when the account has a lower posting limit. The creator can trim the video in TikTok. [TikTok allows up to five pending uploads per account in any 24-hour period](https://developers.tiktok.com/docs/en/content-posting-api-reference-upload-video). On `spam_risk_too_many_pending_share`, ask the creator to publish or discard pending drafts in TikTok before trying again.

**Direct Post limits.** Until audited, only private accounts can post directly, only with `SELF_ONLY`, and at most five distinct users can post directly per 24 hours. This cap differs from the Sandbox account list. TikTok also applies client and creator quotas. The creator limit varies, typically around 15 posts per 24 hours across all Direct Post clients. Handle API responses instead of hard-coding that estimate. [Direct Post restrictions](https://developers.tiktok.com/docs/en/content-sharing-guidelines)

## 2. Connect one account from Windows

The Windows app requests `user.info.basic` for the profile, `video.publish` for direct posting and `video.upload` for drafts. Users with an earlier session should choose **Disconnect** and then **Connect TikTok** to grant upload access. The [service](../backend/README.md) handles authorization, creator information, initialization and status. The Windows app sends video directly to TikTok via `FILE_UPLOAD`. Use loopback for development and HTTPS for a hosted service. [Transfer guidance](https://developers.tiktok.com/docs/en/content-sharing-guidelines)

- [x] Bind a temporary listener to `127.0.0.1` on an available port. Open the system browser and use the same concrete `http://127.0.0.1:<port>/callback/` for the request and exchange, including the trailing slash. Generate single-use `state` and PKCE values for each attempt. Validate the callback, cancellation and timeout. TikTok Desktop specifies `S256` with a hex-encoded SHA-256 challenge. [Desktop Login Kit](https://developers.tiktok.com/docs/en/login-kit-desktop)
- [x] Send the code, verifier and exact redirect URI to the service for exchange. Keep `client_secret`, access and refresh tokens on the server. Bind sessions to the correct `open_id`, check granted scopes, use returned expiration times and atomically replace rotated refresh tokens. Support revoke, cleanup and reconnect. [Token management](https://developers.tiktok.com/docs/en/oauth-user-access-token-management) · [Token exchange](https://developers.tiktok.com/docs/en/oauth-get-a-user-access-token)
- [x] The hosted Windows build saves the opaque session, pseudonymous account ID, API origin and expiry in [Windows Credential Manager](../lib/src/platform/windows/tiktok_session_store.dart). On reuse, the client checks expiry and removes invalid sessions. A temporary service failure leaves the session available for retry. HTTP loopback builds, other platforms and clients unable to save credentials keep the session in memory only. Each post requires fresh consent.
- [x] The server expires a session after 24 hours. A new login replaces it. The [store](../backend/internal/service/store.go) encrypts credentials and keeps posting attempts for 48 hours. No video or captions are saved in SQLite.

**Acceptance** — A creator can connect, verify the account, disconnect and reconnect. With `user.info.basic` and `video.upload`, a creator can send a draft even if they decline `video.publish`. Local export remains available without a connection.

## 3. Build the posting form and validation

Default to **Draft** for public accounts while the audit is pending and **Direct Post** for eligible accounts. For **Draft**, explain that the creator finishes the video from TikTok’s Inbox. Do not send a caption, audience, disclosures or interaction settings with the video. A creator’s choices in **Direct Post** apply only to that mode.

For **Direct Post**, the Windows editor follows [Query Creator Info](https://developers.tiktok.com/docs/en/content-posting-api-reference-query-creator-info) and the [posting UX guidelines](https://developers.tiktok.com/docs/en/content-sharing-guidelines). The service enforces private posting until the Direct Post audit is approved.

- [x] For sessions with `video.publish`, call `POST /v2/post/publish/creator_info/query/` when opening the form. Show the current nickname. Stop direct posting on a ban or quota error, including an HTTP 200 with a non-`ok` error code. Reset the form on account change.
- [x] Keep the selected segment visible and playable in the editor alongside the export panel. Allow an editable caption with mentions and hashtags up to 2,200 UTF-16 code units. Leave private gallery tags and filenames out of the caption. Add no app watermark or promotion. Support the optional `is_aigc` declaration when applicable. [Video fields](https://developers.tiktok.com/docs/en/content-posting-api-reference-direct-post)
- [x] Populate the audience dropdown from `privacy_level_options`. Require a manual choice with no default, even for **Only me**. In audited mode allow the supported options returned for that creator, including **Everyone**, **Friends**, **Followers** and **Only me**. Disable unavailable choices with an explanation while unaudited. Start Comment, Duet and Stitch unchecked. Grey out prohibited options and invert the allowed choices into the API's `disable_*` flags.
- [x] Start commercial disclosure off. When enabled, disable **Post to TikTok** and show a tooltip until the creator selects a brand option. Send both `brand_organic_toggle` and `brand_content_toggle`. Show **Promotional content** for **Your brand** alone. **Branded content** requires **Everyone** or **Friends** and displays **Paid partnership** and the [Branded Content Policy](https://www.tiktok.com/legal/page/global/bc-policy/en), including when both options are selected. Disable conflicting choices in either order without changing the audience automatically.
- [x] Immediately above **Post to TikTok**, show TikTok's prescribed consent with a link to **Music Usage Confirmation**. Explain automatic upload and processing delays. Require explicit confirmation for each post. Stop if conversion fails or the creator cancels it.
- [x] After encoding, recheck the creator and probe the file. Require a readable, nonempty MP4, supported codec, 23–60 fps, 360–4096 pixels on each axis and duration within `max_video_post_duration_sec`. Verify the file size and modification time again before sending. Test very short clips because [the editor permits 100 ms](../lib/src/editor/editor_view_model.dart#L55). Keep any unsupported export accessible locally and explain the issue. [Media requirements](https://developers.tiktok.com/docs/en/content-posting-api-media-requirements)

TikTok accepts H.265 and recommends H.264. The [TikTok export plan](../lib/src/export/encoding_plan.dart) preserves frame rates from 23 through 60 fps, converts lower rates to 24 fps and caps faster recordings at 60 or 59.94 fps. Audio uses AAC at a target of 256 kb/s when present. Both modes enforce the 4 GB transfer limit. [Media requirements](https://developers.tiktok.com/docs/en/content-posting-api-media-requirements)

**Fast** encodes HEVC with NVENC, Quick Sync or AMF. Its variable bitrate target scales with frame size and frame rate. At 1080p60 it targets 20 Mb/s with a peak of 40 Mb/s. A hardware failure falls back to **Quality**, which uses x265 CRF 14 with the slow preset. The Quality ceiling reaches 100 Mb/s for short clips and drops to about 50.3 Mb/s for ten minutes with audio. Peaks above 40 Mb/s use HEVC Level 5.1 High tier. Planning reserves 5% for rate variation and allows for audio, MP4 overhead and the encoder buffer. The engine checks the actual file and retries at a lower rate above 4,000,000,000 bytes.

## 4. Upload once and track the result

| Step | Responsibility | Success condition |
| --- | --- | --- |
| Initialize | `POST /v1/posts/drafts` calls [`POST /v2/post/publish/inbox/video/init/`](https://developers.tiktok.com/docs/en/content-posting-api-reference-upload-video) with just `source_info`. `POST /v1/posts` calls [`POST /v2/post/publish/video/init/`](https://developers.tiktok.com/docs/en/content-posting-api-reference-direct-post) with `source_info` and confirmed `post_info`. Both use `FILE_UPLOAD`. | Persist `publish_id` against the creator and attempt before returning the signed `upload_url` and `chunk_size` to Windows. Guard against double-clicks and repeated requests. |
| Transfer | Windows streams [sequential PUTs](https://developers.tiktok.com/docs/en/content-posting-api-media-transfer-guide) within one hour. Each request includes the MP4 content type, actual byte length and byte range. Include any remainder in the last chunk. | Expect HTTP 206 for intermediate chunks. Show processing only after a final HTTP 201 or a status response confirming that `uploaded_bytes` equals the file size. |
| Reconcile | Both modes use `GET /v1/posts/{attempt}`. The service calls [`POST /v2/post/publish/status/fetch/`](https://developers.tiktok.com/docs/en/content-posting-api-reference-get-video-status) by `publish_id`. After confirmed receipt, the desktop checks after 3, 6 and 12 seconds, then every 15 seconds for up to two minutes total. | On `SEND_TO_USER_INBOX`, stop desktop tracking and direct the creator to their TikTok Inbox. Only `PUBLISH_COMPLETE` confirms publication. Show an actionable reason on `FAILED`. |

Use one chunk up to 16 MiB. For larger files, use 8 MiB chunks and round `video_size / chunk_size` down.

The [transfer policy](../backend/README.md#video-transfers) limits connection, idle and response waits to 12, 45 and 30 seconds respectively. Retries wait 2, 5 and 10 seconds and require a 5xx response or a confirmed byte boundary. Never replay a final PUT after losing its response if the entire body may have reached TikTok.

`PROCESSING_UPLOAD` alone can mean TikTok is still waiting for bytes. If receipt is uncertain or the automatic checks time out, offer **Check draft status** or **Check post status** and **Dismiss**. A manual check queries the existing attempt once. Dismissing clears local tracking without cancelling the upload.

Respect per-token limits of 20 creator queries, 6 initializations and 30 status requests per minute. Test expired URLs, revoked access, changed privacy options, 429s, 5xx responses and connection loss after the final byte. Never automatically start a second publication.

## 5. Verify and release

- [x] **Automated checks.** Test desktop consent, local callback validation, metadata checks, single and multi-part uploads, status recovery, encryption, token rotation, account isolation and duplicate handling. The [desktop contract test](../backend/internal/service/desktop_test.go) runs Flutter against Go and SQLite without contacting TikTok.
- [x] **Production hosting.** The Production API replaced the hosted Sandbox on HTTPS port 443, with a new database, storage key and OAuth credentials. Verified the Production client ID, readiness, session enforcement and HTTPS access from the Dart transport. See the [Windows test procedure](../backend/README.md#production-test).
- [ ] **Production operations.** Confirm the first automated certificate renewal and check reboot recovery during scheduled maintenance. Restore supported OS security coverage before a wider rollout. Keep production credentials and data separate.
- [x] **Wider visibility implementation.** Flutter and Go validate the chosen audience and disclosure combination against the current creator settings. The [desktop contract test](../backend/internal/service/desktop_test.go) exercises both modes with simulated TikTok responses. Leave [`PAM_TIKTOK_AUDITED`](../backend/README.md#service-configuration) off until the production client passes the Direct Post audit.
- [x] **Direct Post production test.** On December 14, 2026 the 1.5.0+12 Windows test build authorized a creator with `user.info.basic` and `video.publish`. TikTok returned `PUBLISH_COMPLETE` for the single creator-initiated `SELF_ONLY` post recorded by the service.
- [ ] **Draft rollout.** The original app review submission says that the build does not request `video.upload` or send drafts. Update the review description and demo to cover the new flow before release. Check the website, policies and screenshots against the build. Deploy the updated service before distributing the new client.
- [ ] **Draft end-to-end test.** Reconnect with upload permission and send an authorized test clip from a public account. Verify that the desktop reports delivery, that the Inbox notification opens the correct video on the phone and that nothing is published automatically. Repeat with a private account.
- [ ] **Transfer coverage.** Roll out the service before the desktop update. Verify [upload diagnostics](../backend/README.md#upload-diagnostics) and confirm the results and captions in TikTok for a file under 5 MB and another over 64 MB. Verify the backend receives no video. Exercise public and branded combinations with test doubles while unaudited.
- [x] **App review.** TikTok approved the Desktop app on December 14, 2026 after reviewing the Sandbox demonstration. [App Review Guidelines](https://developers.tiktok.com/docs/en/app-review-guidelines)
- [x] **Direct Post audit submission.** TikTok confirmed receipt of the [audit application](https://developers.tiktok.com/application/content-posting-api) on December 14, 2026. The submission includes a Production recording of authorization, editing and a completed private post.
- [ ] **Public visibility.** Wait for audit approval before enabling broader visibility on the server. Verify posting with an authorized public account and update the availability notices. [Audit and visibility](https://developers.tiktok.com/docs/en/content-posting-api-reference-direct-post)
