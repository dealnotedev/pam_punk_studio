# Bringing Text, Stickers and Fun into the clip editor

December 15, 2026 · Original proposal based on the [experiments](studio-research.md)

The file storage design below predates the move to SQLite. See [Save and reopen an edit](../README.md#save-and-reopen-an-edit) for current behavior.

The first useful release lets someone trim a single recording, add a punchline, drag a sticker, trigger a reaction at the playhead, reopen the edit, and save the result from either existing export profile. The unchanged trim flow stays available. Multi-clip editing, automatic subtitles, tracking, posting to additional services and a general-purpose audio timeline are outside this project.

## The first user journey

1. Open a clip, trim it, then choose **Text**. A centered caption appears at the current time. The field has focus and the whole sample text is selected. Type a replacement, choose a style and drag the caption.
2. Choose **Stickers**. Select an original burst or import a local PNG. A strip under the existing timeline shows exactly when it is visible. Drag either edge, duplicate it or move it behind the text.
3. At the payoff, choose **Fun → Punch**. Play the short preview in the picker or insert at the playhead. A camera punch, a sound and a sticker appear as one group. Silence just the sound or replace the sticker. Undo the insertion in one step.
4. Choose **Export**. The framing, duration, audio presence and profile in the summary match the picture. Preview the finished file before any existing posting action. Reopen the project later with the original clip intact.

### Interaction decisions to test

- Keep the current player, transport and trim controls. Switch the existing side pane between editing and export. A permanent fourth column would crowd the 560 px editor. Reuse the [workspace breakpoints](../lib/src/editor/clip_workspace.dart), including the overlay and focus barrier on narrow windows. Keep the video mounted. When the picker obscures the picture, collapse it automatically after insertion.
- Give an inserted object up to two seconds of visibility, clamped to the selection. At the final frame backfill from the end. Position a new object away from the transport. Display the start and end time and let users adjust them numerically. The example duration and position are proposed defaults to try.
- Show only the selected item or collapsed group's timing strip by default. An ordered layer list handles occlusion, visibility, reordering, group children and deletion. Distinguish moving a strip from trimming its edges. Keyboard arrows nudge the selected object on canvas or step the focused time handle by a frame. Esc cancels a gesture. Preserve typing, IME composition and text undo while a text field has focus.
- Treat the visible video rectangle as the canvas. An empty tap retains play/pause. An object tap selects. A drag captures that pointer until release or cancellation. Scale uniformly, rotate around the center, snap to guides, and let the layer list reach fully transparent or overlapping objects. Never render handles, guides or the cursor into the MP4.
- Apply the [shared UI guide](ui-components.md) to the drawer, fields, toggles, timing controls and dialogs. Use the Studio themes, fonts and English localization entries. Use only original glyphs in `packages/pam_punk_icons` through `PunkIcon`. Render clip artwork separately from control icons. Any switch or checkbox responds only on the control, with an accessible label and passive surrounding row. Respect reduced motion in picker previews and UI transitions.
- Keep framing stable after closing the drawer. Start a new edit from the current format. On a deliberate aspect change preserve normalized centers and uniform object proportions, show the result immediately, and flag clipping. Remember per-format adjustments when switching back. Use the same [editor framing](../README.md#crop-the-video) for both Discord and TikTok.

## Architecture

| Owner | Responsibilities and integration |
| --- | --- |
| Project and history | Immutable versioned data, insert / move / trim / group / undo, source identity and asset resolution. Keep the timeline evaluator pure Dart. Start from the [timeline prototype](../tools/studio_lab/timeline/scene.dart). |
| Composition | Compile the project plus the current [ExportPlan](../lib/src/export/encoding_plan.dart) to output geometry and a rational frame clock. One evaluation per tick returns the source time, camera, ordered drawing instructions and audible cues. Preview, copy frame and export consume these decisions. |
| Artwork | Shape text once per style and layout. Supply intrinsic pixel bounds with stroke, shadow and animation padding. Keep reusable pictures and decoded sticker frames in a bounded cache. Both interactive and export painters use the same art and transforms. |
| Editor | [Editor](../lib/src/editor/editor.dart) and [EditorViewModel](../lib/src/editor/editor_view_model.dart) own the playhead and gestures. Extend [PreviewViewport](../lib/src/editor/preview_viewport.dart) with a shared fitted rect. Put a clipped overlay painter above the camera-transformed video and below the controls. Share the geometry of [ClipTimeline](../lib/src/editor/clip_timeline.dart) with its new timing strip. |
| Export | [ExportSession](../lib/src/export/export_session.dart) freezes a snapshot. [VideoEngine](../lib/src/media/video_engine.dart) retains hardware probing, process ownership, fallback, size checks and publication. A composition compiler produces validated filter arguments and repeatable asset inputs for each attempt. |
| Presets | Save an expanded collection of children and a recipe ID and revision. The recipe is only required at insertion. A child can be replaced, muted or removed. Preview a candidate against a temporary snapshot. |

### State and timing contract

- Store schema version, project ID, source locator plus fingerprint, source trim in integer microseconds, canvas format, layer order, assets, group IDs and recipe revisions. Store text and style attributes, font identity, line breaks, alignment, sticker reference, normalized center, width as a fraction of canvas width, angle, opacity, in/out times and easing. Preserve numeric precision in JSON. A frame-rate change must leave wall-clock durations stable.
- Each layer has an explicit clock. Ordinary annotations stay anchored to the original source and keep their animation phase through trim changes. Reactions can use group-local output time. At a hold, the source stops and the reaction continues. Beyond it, subsequent source-anchored items follow the shifted source. Specify what should happen to each child when a group is trimmed or a hold is removed. Reject intersecting time-changing groups in the first version.
- Use half-open intervals. Compute each tick from its index, never repeated addition of rounded durations. Derive preview ticks from the latest player position, with the measured 1 µs tolerance limited to native player reports. Preserve exact editor seeks. A decimal rate needs a rational representation as well. Resolve the video frame count against the actual selected source and plan. Recompute it when a 60 fps Discord selection falls to 30 fps.
- Evaluate audio boundaries as rounded absolute sample positions on the same output clock. Never assume a fixed sample count per video frame at fractional rates. Schedule a hit once when playback crosses it, skip stale events on seek and re-arm on rewind. On pause, buffering, speed change or device switch stop outstanding sound and resynchronize. Prototype a pre-mixed short proxy for preview if independent sound playback drifts.
- Use the post-rotation, square-pixel, cropped and padded video as the camera input. Draw text and stickers in output coordinates after the camera. The ordinary playback controls remain outside this transform. The [timeline measurements](studio-timeline-lab.md) show why the outer player widget is an incorrect coordinate system.
- A gesture updates a temporary working copy. Commit one undo record on pointer-up, discard it on cancellation. Bound history by memory. Autosave after committed changes with a short debounce and flush on project changes or exit. Store a validated temporary sibling before replacing the last good project. Keep a recovery copy for interrupted writes. Never touch the recording.
- Keep managed imports in a project asset directory keyed by content digest. Preserve relative references and codec metadata. On missing media offer relink and keep positioning data, including through catalog moves. Reject unknown project versions without overwriting them. Enforce file, decoded-pixel, duration and memory limits before allocating large sequences. Use generated local filenames for FFmpeg inputs. Pass process arguments directly and compile only known expressions from bounded numbers.

## Implementation sequence

Each row can be reviewed and tested independently. The numbers are proposed engineering effort in person-days for one contributor familiar with this project. They include local tests and exclude artwork production, hardware availability and external review. Re-estimate after steps 1 and 3.

| Step | Deliverable | Exit criteria | Effort |
| --- | --- | --- | ---: |
| 1 | Runtime and comparison harness | Stage a separate FFmpeg 9.1 build with CPU overlay. Verify alpha, pixel formats, filter list, package delta, retries and GPU encode. Record baseline Windows playback with a numbered clip. | 2–4 |
| 2 | Project, history, storage and clock | Load, save, undo and reopen a generated scene. Reject invalid data. Pass trim, crop, reverse seek, mixed FPS and missing asset tests. No change to an empty export. | 3–5 |
| 3 | One complete caption | Insert editable text, drag, trim its strip, save, reopen, copy a composited frame and export through both profiles. Compare displayed markers with decoded output. | 4–6 |
| 4 | Shared manipulation and styles | Resize, rotate, opacity, stacking, duplication, keyboard selection and snap guides. Add three styles and two entry/exit motions. Verify both themes and compact widths. | 3–5 |
| 5 | Stickers | Place built-in artwork and imported PNGs. Decode GIF and WebP by frame duration. Test transparency, loop count, rewind, memory pressure and a missing asset. | 3–5 |
| 6 | Fun without a duration change | Insert and edit grouped artwork, camera punch and optional sound. Mix stereo and silence, test overlapping sound peaks, replay after seek, drift and a silent source. | 4–7 |
| 7 | Release verification | Exercise large and unusual media, cancellation, retries, hardware fallback, project recovery and normal playback. Publish a compatibility matrix and content provenance. | 3–5 |
| 8 | Optional duration-changing release | Add a hold, then replay after the hold passes every timing, budget, audio and preview check. Introduce a composition clock capable of pausing or repeating the source. | 5–9 |

**Milestones.** Steps 1–3 give a vertical slice in an estimated 9–15 person-days. Steps 1–7 total 22–37. Step 8 has a separate decision because it changes the meaning of duration throughout the editor. A caption that can be reopened and exported is the first checkpoint. If step 1 rules out the planned runtime, re-evaluate the schedule before adding more tools.

## Runtime changes and fallbacks

1. Stage an isolated copy of the [FFmpeg build profile](../windows/ffmpeg/build-runtime.sh). Enable `overlay` and assert `OVERLAY_FILTER`, PNG decoding, raw video input, the chosen alpha formats and file/pipe access. Extend checks to any transitive dependencies actually required by configure. Keep the existing protocol allowlist. Verify builds on a clean installation without a global FFmpeg. Compare the staged runtime size and hashes against the current one.
2. Insert composition after the existing pre-roll, FPS, rotation, pixel aspect, crop and fit logic. Preserve the existing single-input path for unedited projects. For a decorated job, initially use CPU frames for filtering and retain the chosen encoder. Explicitly select the labeled graph outputs. Prefer one cropped PNG per stable visible span. Evaluate animated translations against local output timestamps. Use a bounded transparent tile for complex transitions. Reuse identical static art while a layer remains unchanged.
3. For tiles use explicit pixel format, rational input rate, dimensions, origin, start and end. Clip tiles to the visible picture, round dimensions and origin for planar 4:2:0, and retain subpixel offsets inside the tile. Limit the number of frames in flight. Unblock a writer on cancel, drain stderr and progress, close the input and clean the job's temporary directory. If the graph becomes large, generate its description in that directory.
4. For Fun add only verified audio filters. Start with `volume`, `adelay`, `amix`, `aeval` and dependencies. Preserve the source track policy. Normalize sample rate and channel layout before applying envelopes. Define peak limiting, short edge fades and a no-audio branch. A silent clip with a sound still needs an AAC budget. Add hold-specific split, reset and concatenation when step 8 lands. Test the same audio policy in preview.
5. Compute `outputDuration` and `hasOutputAudio` before planning bitrate, TikTok duration checks, progress and file-size retries. Source validation still checks the source trim. Keep both x265 passes visually identical. Rewind every stream and recreate the same graph on retry. Invalidate first-pass statistics when geometry, clock, rendering or content changes. Verify the old 20,000,000-byte Discord guard and profile-specific TikTok limits.
6. If a GPU fails, preserve the full composition on software fallback. If an asset is missing, a format unsupported, or a renderer fails, stop with an actionable error. Never silently produce a clean clip or post with elements missing. Keep TikTok posting behind the existing deliberate user action. Leave production settings and credentials untouched.

## Acceptance tests before release

| Area | Required test and proposed pass condition |
| --- | --- |
| Preview | On Windows profile or release builds, play the same 60 s numbered 1080p60 source with 0, 2, 10 and 30 visible items. Log UI and raster p50/p95/p99, presented gaps, dropped frames, working set and graphics memory. Target UI and raster p95 individually under 16.7 ms for two layers on reference hardware. Verify the display independently of Flutter timings. |
| Synchronization | Film or capture numbered frames with alternating overlays and loopback audio. Test 0.5×, 1×, 2×, pause, seek, loop, buffering and focus changes. Require exact paused/encoded frame selection, no accumulating drift, and live overlay and sound within one output frame after settling. |
| Geometry | Exercise 16:9, 9:16, 1:1, odd crop offsets, rotated and anamorphic content, high DPI, panel transitions and copied frames. Check centers and bounds to within one output pixel on uncompressed reference frames. Include near-edge shadows and translucent contours. |
| Text | Multiline, long unbroken words, combining marks, bidirectional scripts, missing glyphs, grapheme-safe reveal, fallback and imported projects with missing fonts. Preview and export must agree on line breaks. Capture fallback choice in diagnostics. |
| Stickers | Transparent PNG, animated WebP and GIF with irregular durations, disposal modes, finite and infinite loops and large inputs. After reverse seeks, compare pixel hashes at exact frame boundaries. Evict inactive images and release decoded frames on project close. |
| Fun | Marker at either endpoint, repeated insertion, overlapping effects, mute one child, no source audio, stereo, 44.1/48 kHz, 29.97/59.94, zoom center and hold at EOF. Check for duplicated hits, clipped audio and unintended shifts. |
| Export | Validate MP4 video/audio stream counts and durations, pixel format, aspect, FFprobe timestamps and per-region errors. Test AV1/HEVC/H.264 inputs, VFR, ten-bit and HDR. Define an SDR conversion policy or block unsupported color paths before release. Exercise NVENC, QSV, AMF, CPU, two-pass size retries, disk full, cancellation, fallback and cleanup. |
| Reliability | Kill the editor during a test autosave in an isolated directory, relaunch, relink moved media, remove an imported file, recover from a corrupt project, cancel during filter startup and repeat export. Verify source hashes and zero stray processes. |
| Scope | Existing Flutter tests stay green. Exports without layers keep their original behavior. No network call from adding, playing or rendering any local element. Verify English UI, complete keyboard navigation and control-only hover and click behavior. |

## Starter library

Use original material or rights-cleared imports with a record of provenance. The lab includes an original starburst and a synthetic impact. The release library below is a proposal.

- **Text** — outlined meme caption, Studio card and clean subtitle. Start with pop, slide and fade, then type-on by grapheme and timed word emphasis.
- **Stickers** — burst, editable callout, pointer, ring and three Pam reactions. Add animated packs after disposal and memory tests. Keep content art separate from the shared control glyph set.
- **Fun** — Punch (short zoom and impact), Oof (burst and duck), Suspicious (slow push-in and optional cue), Celebration (a deterministic burst of colored paper). Store random seeds. Avoid rapid flashing. Add Hang Time or replay once the duration-changing release is ready.
