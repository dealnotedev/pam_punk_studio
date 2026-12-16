# Studio Creative Tools remediation plan

16 December 2026 · `feature/studio-creative-tools` · `fceef1d...7315a61` · 30 commits, 233 changed files

**Keep this branch in internal testing.** P0 rows 1–3 landed in `a17d964` and P1 rows 5–6 in `d94613b`. P2 work covers row 7. Row 4 remains deferred, including changes to FFmpeg packaging and licensing.

[All 277 audit IDs and their disposition](studio-audit-triage.md) · [Evidence](#evidence) · [Delivery order](#delivery-order) · [Release checks](#release-checks)

The 15 December audit counted 356 findings after rejecting 20. Deduplication within the code and UX reviews left 147 and 130. Both critical UX reports describe the same failure. Code and UX still overlap, so 277 is a count of records. The plan groups them by outcome. It does not require 277 separate changes.

| Decision | IDs | Example |
| --- | ---: | --- |
| Fix | 92 | Restore a safe export path after a project read failure. |
| Verify before changing | 83 | Count VFR recovery seeks and measure their cost. |
| Design decision | 51 | Persist trim and crop or introduce timeline zoom. |
| Keep current behavior | 10 | Leave the timecode read-only and use Precise trim. |
| Maintenance | 41 | Share test fixtures and isolate export planning as the relevant code changes. |

## P0 implementation check · 16 December

Work covers rows 1–3. Runtime distribution in row 4 remains separate. The evidence below records the original failures at the review revision. The project files, backups and migration checks described here predate the move to SQLite. See [Save and reopen an edit](../README.md#save-and-reopen-an-edit) for current behavior.

| Area | Implemented and tested | Remaining verification |
| --- | --- | --- |
| Project safety | [Load and save tests](../test/caption_controller_test.dart) and [dialog tests](../test/project_dialogs_test.dart) cover cancelled close, retry, multiple unsaved clips and local export after a failed read. [Store tests](../test/caption_store_test.dart) exercise transaction rollback, confirmed reset of damaged edits and concurrent changes. | Exercise ordinary window close during a running job, forced process termination and low disk space on a Windows installation. |
| Identity and history | The v6 JSON snapshot stored trim, applied crop and a stable ID. Explicit relink checked the destination, validated the edit and rolled back a failed catalog commit. Tests reopened all five layer types after a rename. Escape cancelled ongoing drags. The recovery and downgrade instructions covered versions 1–5. | Lookup still depends on path, size and modification time. A different file with all three unchanged cannot be distinguished. Relink requires an explicit gallery action. |
| Timing and rendering | [Numbered frame tests](../test/time_export_test.dart) cover high-rate slow motion, fractional passes, delayed video and leading audio. [Decoder tests](../test/frame_decoder_test.dart) cover variable cadence. [Visual tests](../test/caption_export_test.dart) cover brief layers, conflicts, rotation, crop and unsupported color compositions. | The timing path still uses a source rate grid up to 240 fps. Arbitrary variable-rate inputs need further comparisons against original presentation times. The HDR guard does not implement tone mapping or certify plain HDR output fidelity. |

The Windows run below passed **770 tests** and skipped **2**. Static analysis and `git diff --check` passed. The H.264 decoder emitted warnings on seek fixtures and Windows audio output was unavailable. Encoded audio was checked from the resulting files. No live post, interactive desktop walkthrough or release build was performed.

```powershell
flutter test --no-pub --reporter expanded --dart-define=PAM_TEST_TIME_EXPORT=true --dart-define=PAM_TEST_GPU_PREVIEW=true --dart-define=PAM_TEST_CAPTION_EXPORT=true --dart-define=PAM_TEST_EFFECT_EXPORT=true --dart-define=PAM_TEST_SOUND_EXPORT=true
```

## P1 implementation check · 16 December

The default Flutter run passed **759 tests** and skipped **48**. The native run below passed **833 tests** and skipped **2**. The time benchmark and the real Windows credential vault test remained disabled. Static analysis and `git diff --check` passed. Some H.264 fixtures emitted decoder warnings. The audio continuity tests used simulated output. No interactive desktop walkthrough, live post or release build was performed.

| Area | Regression coverage | Remaining checks |
| --- | --- | --- |
| F · Playback | [Decoder tests](../test/frame_decoder_test.dart) cover a bad packet, sustained corruption, truncated input, preview retry and a pending frame copy. [Image tests](../test/preview_image_test.dart) exercise cancellation, timeout and late completion. [Audio tests](../test/live_audio_test.dart) check continuous samples after 60 gain changes and undo in linear and paged playback. The decoder launch count and queue reset count do not increase during these edits. | Listen on a physical device, disconnect a GPU and force a real read error during playback. Track VFR seeks and frame delivery separately. |
| G · Libraries | [Sound tests](../test/sound_library_test.dart) hit both quotas, restart after removal, preserve newer or damaged data and reload archived references. [Sticker tests](../test/sticker_library_test.dart) cover reloading unlisted artwork and releasing decoded pixels. [Preset tests](../test/fun_library_test.dart) exercise all 34 built-ins and plan shifts, shortened layers and omissions. | Local archives still consume disk space. Test repeated undo and clip switches under real memory pressure. |
| H · Export | [Job tests](../test/export_session_test.dart) exercise storage estimates, cancellation, deterministic failures, hardware fallback and a competing output file. The next export checks the working volume for marked, inactive job directories older than 24 hours. [Drawer tests](../test/export_drawer_test.dart) distinguish the source range from the edited duration. | Free space is an estimate and can change during a job. Verify a forced shutdown, disk exhaustion and publication with different physical drives. |
| I · Controls | [Focus tests](../test/editor_shortcuts_test.dart), [caption tests](../test/caption_drawer_test.dart), [crop tests](../test/crop_overlay_test.dart) and [group tests](../test/group_actions_test.dart) cover keyboard activation, composition, crop confirmation and destructive actions. [Timeline tests](../test/caption_timeline_test.dart) verify the conflicting interval after a rejected group move. | Check screen reader announcements, both themes and real input methods on Windows. |

The native run used Windows 10.0.26300, FFmpeg 9.1 and a test copy of the runtime with `pam_preview.dll` rebuilt from [the preview reader](../windows/ffmpeg/pam_preview.c). The test DLL SHA-256 was `0B3782960F69646DFE51C325E6B32711D744A61ED1E8A2C7048DB6283E015D2B`. Use an equivalent freshly built runtime for the recovery cases. The original staged binaries and distribution recipe are unchanged.

```powershell
$runtime = 'build/preview-p1-04152/ffmpeg.exe'
flutter test --no-pub --reporter expanded --dart-define=PAM_TEST_TIME_EXPORT=true --dart-define=PAM_TEST_GPU_PREVIEW=true --dart-define=PAM_TEST_CAPTION_EXPORT=true --dart-define=PAM_TEST_EFFECT_EXPORT=true --dart-define=PAM_TEST_SOUND_EXPORT=true --dart-define=PAM_TEST_PREVIEW_RECOVERY=true "--dart-define=SOUND_TEST_FFMPEG=$runtime" --dart-define=SOUND_TEST_GENERATOR=ffmpeg
```

## P2 implementation check · 16 December

The default Flutter suite passed **790 tests** and skipped **48**. The P1 native command and test runtime above passed **864 tests** and skipped **2**. The time benchmark and real Windows credential vault test stayed disabled. H.264 corruption fixtures produced decoder warnings. Static analysis and `git diff --check` passed.

| Area | Change and evidence | Still to verify |
| --- | --- | --- |
| J · Timeline | [Editing tests](../test/editing_timeline_actions_test.dart) use a 15 s selection in a 5 minute recording at 1280 × 720 and 1600 × 900 in both themes. After **Fit selection**, the filmstrip and an empty track both seek to 127.500 s at the center. A one-second drag updates the interval label, undo restores the layer and returning to the full view preserves redo. Ctrl+wheel anchors the source under the pointer. Shift+wheel pans. [Window tests](../test/timeline_window_test.dart) cover microseconds, clamping and tick alignment. The simple view and export drawer report fully excluded layers. | Check pointer targets at high Windows display scaling, especially by the scrollbar. Test scrubbing while the thumbnail reader is busy on a long recording. |
| J · Selection | [Canvas tests](../test/caption_overlay_test.dart) check selection after one 16 ms test pump, double-click editing and movement of the selected layer beneath overlapping artwork. The recording and result clocks have distinct labels. The [preview button](../lib/src/editor/preview_playback_controls.dart) explains the edit lock and returns to the paused source. | Exercise real pointer timing and entry animations in the desktop editor. |
| K · Presentation | [Time fields](../test/timeline_timecodes_test.dart) preserve the full timestamp across focus changes. Import limits come from the libraries. Numbered foreground layers expose stacking order across groups. [Quality tests](../test/preview_quality_control_test.dart) cover portrait, wide and small recordings. [Settings tests](../test/app_settings_test.dart) exercise retry after a storage failure. | Check screen reader output, enlarged text and first-use comprehension on Windows. |
| L · Playback and diagnostics | With ten layers and 60 simulated position updates, the [playback test](../test/editing_timeline_actions_test.dart) counted 60 replacements each of the Undo tooltip widget and filmstrip row before isolating the playhead. Both counts fell to zero while the marker and clock advanced. [Thumbnail tests](../test/timeline_thumbnails_test.dart) verify one report per failed batch, partial reuse, cancellation and bounded caching. [Three conversion runs](preview-quality.md#timeline-thumbnail-conversion) measured a median 55.59 ms of sequential PNG conversion per 64 tiles. | Measure delivered frames, UI and raster p95, audio gaps, memory and seeks in matched release runs with 0, 2, 10 and 30 layers. Widget identity counts and serial conversion timings cannot establish playback frame rate. |

This pass keeps the full recording as the initial view. Zoom is local to the layer editor. Snapping, docking, replacing assets in place and previewing presets before insertion remain design work. Release profiling of the gallery, sound mix, animated grids and export filters remains open. No interactive desktop session, physical audio check, live post or release build was performed.

## Evidence

These checks were run against the audited commit on Windows. The extra probes used temporary files and synthetic inputs. Turn them into permanent assertions alongside each fix. A passing characterization probe records current behavior, including defects.

| Case | Observed | Decision |
| --- | --- | --- |
| Future project version | Opening a v99 project twice produced two failures. After flush, `ready` was false and the bytes were intact. The [export button](../lib/src/editor/editor.dart#L2576) and the [export command](../lib/src/editor/editor.dart#L1518) both require readiness. | Keep write protection. Provide recovery and an explicit local-only bypass. The current UI already shows a generic retry message. |
| Slow Motion | A 1 s, 120 fps source with IDs 0–119 at 0.5× exported 120 frames at 60 fps. Only 60 distinct IDs survived, starting 0, 0, 2, 2. | Fix resampling before release. Correct duration alone misses the loss. |
| Replay | Three 817 ms passes at 30 fps gave 74 frames on both paths. RAM and the preview clock started at 0, 25, 49. The disk graph started at 0, 25, 50 with 25 mismatched IDs. | Fix per-pass indexing. The test forced the disk branch with the UHD pixel budget on a small source. |
| Short caption | A visible caption at [8,333 µs, 16,667 µs) produced zero overlays in [captionOverlays](../lib/src/editor/text/caption_export.dart#L31) at 60 fps. | Handle sub-frame intervals deliberately. This probe checked the plan before encoding. |
| Color | On a 10-bit PQ/BT.2020 source, a white PNG exported as Y=235 in 8-bit video still tagged PQ/BT.2020. The 10-bit BT.709 control also gave Y=235, tagged BT.709. | No explicit mapping for SDR artwork on PQ. Treat transfer and primaries separately from bit depth. Actual monitor appearance and HLG remain untested. |
| Space | In a widget harness with the editor's [shortcut binding](../lib/src/editor/editor.dart#L1597), focused `RippleIcon` received zero taps and playback fired once. | Fix unguarded controls. Existing menu and field handling must keep working. |

### Standards

- **Confirmed UI rule breach.** [Preset deletion](../lib/src/editor/editor.dart#L1108) uses plain dialog actions. Apply the [beveled dialog pattern](ui-components.md#layout-and-feedback) and shared buttons. A Material base class by itself does not establish a violation.
- **Preserve deliberate choices.** Keep the [documented editing controls](ui-components.md#layout-and-feedback), separate grouping checks, read-only playhead, video-only drops and empty-canvas playback. Maintain the simple view and Done in the title bar. Keep checkbox and switch input and hover confined to the control with an accessible name. Use original `PunkGlyph` drawings through `PunkIcon`.
- **Engineering judgment.** A large widget, nullable layer payloads and repeated layouts increase change cost. Cover shipped `insert` and `inspect` modes first. A wrapping text selector needs a compatible shared control. Direct substitution of the icon-based toggle could break narrow windows.

### Spec

- **Missing recovery.** The [original design](studio-implementation-plan.md#state-and-timing-contract) calls for source identity and recovery. [The current store](../lib/src/editor/text/caption_store.dart#L31) uses file path, size and modification time. [Catalog relink](../lib/src/catalog/clip_rating_store.dart#L262) moves annotations. The old project can become unreachable while its JSON still exists. Automatic attachment to any replacement file would break [changed-file isolation](../test/caption_controller_test.dart#L892).
- **Partial persistence.** The [current guide](../README.md#crop-the-video) limits crop sharing to the open clip. The initial design went further. Saving committed trim and crop is a proposed product change worth taking early because it preserves layer placement. Unified undo can follow separately.
- **Actual mismatch.** [Time presets](speed-and-time.md#time-presets) promise all members. [Insertion](../lib/src/editor/editor.dart#L1051) can skip late members or trim them without warning. Grouped timing across a reaction is intentional. Keep it.
- **Scope.** Previewing a preset before insertion, replacing an asset in place, docking panels and zooming the timeline are enhancements. Keep the new time tools described in the current guide even though the earlier plan split them into a later release.

The three standards observations include one direct rule violation in the preset dialog. Of the four spec observations, the most urgent is recovery after a failed project read.

## Delivery order

Each row is a reviewable outcome. Split changes to persisted formats, native binaries and editor UI into separate pull requests. Letters refer to the [decision register](studio-audit-triage.md). Start by adding a failing regression for each confirmed defect. For an uncertain claim, record the fixture, trace and decision before changing production behavior.

| Order | Work | Dependency | Completion condition |
| --- | --- | --- | --- |
| 0 | Windows checks and reproducible fixtures (M) | Start now | Run the standard suite and a separate native job. Record the exact runtime, switches and skipped cases. |
| 1 | Read failure recovery and failed saves (A) | Start now | A damaged project remains intact, an explicit local export succeeds and a failed save cannot disappear on ordinary exit. |
| 2 | Stable identity and framing (B) | Recovery path | Relink is conflict-safe. Reopening restores the same crop and selection even without layers. |
| 3 | Export timing and color (C, D) | Start with fixtures in parallel with 1 | Pass the frame-ID checks and prevent unsupported color output. |
| 4 | Runtime packaging (E) | Deferred | Verify actual loaded modules, package contents, matching sources and notices before distribution. |
| 5 | Preview, audio and asset safety (F, G) | Audio can start now. Asset deletion needs reliable reference checks. | No silent truncation, recoverable quotas, bounded decode failures and continuous source audio on parameter edits. |
| 6 | Export errors and controls (H, I) | Can ship independently in small changes | No pointless retries on storage failure. The keyboard activates the intended target. Destructive actions are clear. |
| 7 | Timeline, presentation and performance (J–L) | Stable frame and project contracts | Test actual editing tasks and publish comparable measurements before and after changes. |
| 8 | Consolidation (M, N) | Regression coverage at each extraction | Remove duplicated behavior without changing saved projects or decoded results. |

The [release checks](#release-checks) apply to the highest-risk paths in these rows. Remaining register items can ship independently. Items marked **Design** need an explicit behavior in the implementing change. Priority reflects user impact and reproducibility, independent of the audit's severity labels.

### 1. Recover before migrating

1. Give [CaptionController](../lib/src/editor/text/caption_controller.dart#L133) explicit load outcomes for a new project, loaded project, temporary read error, invalid data and newer format. Keep a missing project distinct from an unreadable one. Allow retry and opening the file location. Retain generation checks across clip changes.
2. Add **Export without layers** only as an explicit local recovery action after a failed read. Display the exact source range and framing to be used. Freeze that choice, recheck source identity after GPU detection and create a separate export snapshot with no time edits, overlays, effects or sound cues. Do not change the saved project or silently fall back during ordinary export. Keep TikTok posting disabled on this path.
3. Preserve the original bytes. Recover valid records from known schemas into a separate copy with a list of omitted records. Revalidate IDs, group membership and time overlaps. Allow at most a documented rounding tolerance for an end just past duration. Never rewrite or guess a future format. Offer a fresh project only after a verified backup.
4. Keep [unsaved edits](../lib/src/editor/text/caption_controller.dart#L705) in memory and retry the pending writes in the [exit handler](../lib/src/editor/editor.dart#L334) before stopping playback. If saving fails, offer **Retry** or **Cancel**. After a forced termination, reopen the last committed project from the catalog.

**First regression set.** Extend [controller tests](../test/caption_controller_test.dart#L910) and cover both the UI and command guards. Use malformed JSON, a future version, a missing project, a read-only folder, a failed write on clip A followed by opening B, and switching clips during recovery export. Check source and project hashes and that no posting command ran.

### 2. Reopen the same edit

- **Identity first.** Add a stable project ID and a binding from recording version to project. Support clips outside the catalog. Resolve exact legacy keys first. On explicit relink, check for destination projects even if the destination has no rating or tags. Stage and validate a new snapshot before committing the binding. Keep the previous binding recoverable across an interrupted update. Use a fingerprint only to suggest matches after moves. Never silently attach edits to changed content.
- **Then v6.** Read versions 1–5 with full-range trim and original framing by default. Store trim in integer microseconds, committed crop ratio and offset, source identity and layers. Preserve a non-default edit when the last layer is removed. Update the unknown-version test from 6 to 7 or higher. Migrate lazily on a successful edit. Retain old files for recovery and document the downgrade path.
- **History next.** Maintain one committed snapshot per gesture, including trim and crop. Keep drag previews transient. Escape cancels the active gesture before dismissing tools. A cancelled gesture writes nothing. Undo must respect focused text editing. Preserve a way to reset to a full, uncropped clip.

**Acceptance.** Round-trip old and new projects, zero layers, off-center 9:16, rotated input and a project containing all layer types. Reopen, undo, relink and compare preview geometry, copied frame, MP4 framing and duration. Test rename, same-path replacement, existing destination edits and failure midway through relink using the [catalog tests](../test/clip_rating_store_test.dart#L433).

### 3. Match export to the edit

**Timing.** [VideoEngine](../lib/src/media/video_engine.dart#L932) applies the [output rate](../lib/src/media/video_engine.dart#L1362) before [TimeFilters](../lib/src/media/time_filters.dart#L13). Moving one filter is insufficient because both counts currently use one rate. Derive a schedule from input presentation timestamps, trim and time passes. Calculate absolute output frame boundaries and 48 kHz audio endpoints separately. Have playback and export consume the same decisions. Keep the inexpensive path for unedited sources.

- Start with numbered frames generated like [time_export_test.dart](../test/time_export_test.dart#L310). Decode the final MP4 with an independent tool. Require IDs 0–119 exactly once for the half-speed case and correct endpoints at 30, 60 and fractional rates. Include 120/144/240 fps sources, delayed video, silent inputs and the Discord rate reduction.
- Give [pamloop](../windows/ffmpeg/vf_pamloop.c) per-pass output lengths and sampling rules or route unrepresentable passes through a bounded alternative. Compare RAM and disk frame IDs at 817 ms × 3, reverse and boomerang. Require 25, 24, 25 frames for the replay case and matching cue boundaries. Preserve both endpoints of each boomerang pass.
- Use half-open intervals throughout. For a nonempty visible layer falling between output samples, propose one nearest in-trim frame. Apply the same decision to captions and effects, and show the effective span. Warn before export when adjacent edits cannot both be represented. Never resurrect a fully trimmed, muted or bypassed item.
- Keep variable-frame-rate costs separate from correctness. Record seeks, decoder reopens and scaled frames for linear playback versus random seek. Only hold a preceding frame across a proven sequential gap. Keep the existing [seek test](../test/frame_decoder_test.dart#L599).

**Color.** Extend the [probe](../lib/src/media/video_engine.dart#L530) with pixel format, transfer, primaries, matrix and range. Until the packaged runtime has a verified conversion, block unsupported HDR compositions before processing, explain why and leave the edit intact. Check existing plain export independently. Avoid blanket rejection of 10-bit SDR or inference from BT.2020 alone. Do not promise automatic tone mapping from a CPU fallback.

For the full fix, define the SDR target, explicitly convert PQ and HLG before applying SDR artwork and effects, and write matching output tags. Verify real luminance and color patches against an independent reference in preview, copied image and decoded export with software and hardware encoding. Include untagged SDR, wide-gamut SDR and translucent edges. Check the [packaged filter list](../windows/ffmpeg/build-runtime.sh#L54) before choosing a conversion implementation.

### 4. Resolve runtime distribution separately

The [build recipe](../windows/ffmpeg/build-runtime.sh#L42) enables GPL, version 3 and x265. It [links the preview DLL](../windows/ffmpeg/build-runtime.sh#L89) against that build, and the [decoder](../lib/src/editor/time/frame_decoder.dart#L64) loads it into the application. [FFmpeg's license documentation](https://ffmpeg.org/doxygen/trunk/md_LICENSE.html) explains the configuration. The audit establishes a packaging risk. It does not determine the license of the entire application.

Propose a separate dynamically linked, LGPL-compatible decoder build without GPL, nonfree or x265 options. Keep the encoder build in the export tools directory. Isolate DLL resolution and verify the actual modules loaded in a clean Windows installation. Inspect release and updater archives, exact matching sources, patches, build settings and notices using [FFmpeg's distribution guidance](https://ffmpeg.org/legal.html). Have the distribution approach reviewed before shipping. No application license change is assumed.

### 5. Stabilize playback and protect assets

**Decode.** [The native reader](../windows/ffmpeg/pam_preview.c#L351) combines failure modes. [A software retry already exists](../lib/src/editor/time/frame_decoder.dart#L487). Distinguish recoverable damage from device loss, real I/O failure and EOF. Bound consecutive invalid packets, drain delayed frames and retry the pending frame on device loss. Inject isolated damage, repeated corruption, truncated input and a lost device. Verify bounded termination, a useful retry action and successful opening of another clip.

**Rendering.** [TimePreview](../lib/src/editor/time/time_preview.dart#L424) already clears its drawing flag in a finally block. The risk is a [future that never settles](../lib/src/editor/time/preview_image.dart#L13). Test missing, late and failing completion. Use explicit error propagation, bounded cancellation and disposal of late images. Confirm pending frame copies settle and closing releases the source.

**Audio.** [LiveAudio.configure](../lib/src/editor/time/live_audio.dart#L183) can reset the [linear stream](../lib/src/editor/time/live_audio_worker.dart#L180) for cue-only changes. Keep source decoding and the playback clock alive. Register samples by ID and send only gain, duck, fade or timing changes for an existing cue. Reserve resets for discontinuities. Count launches and output gaps during a sustained slider drag, including undo. Require zero extra source decoder starts on parameter-only changes. Test paged playback separately and listen on a real device.

**Imports.** Retain [documented limits](sound-fx.md#sound-fx). Verify both the 128-file limit and five-minute limit using independent fixtures. Remove an unused item, restart and import again. Never unlink original user files. Protect references in saved projects, presets, recovery copies, undo history and live exports. If references cannot be established, offer non-destructive library hiding and explain when quota can be reclaimed. Evict decoded sticker pixels separately from deleting files. Test memory pressure, undo and reloading by digest.

**Presets.** Validate every member before mutation. If the selection is too short, offer to shift the whole recipe earlier when possible or explicitly review truncation. Cancel leaves the timeline unchanged. One accepted insertion yields one undo step. Verify missing media, collisions and insertion near both endpoints.

### 6–8. Finish the editor in small changes

| Work | First change | Verify before expanding |
| --- | --- | --- |
| Export lifecycle | Estimate scratch space including disk repeats on the working volume. Stop retries on invalid graphs, full disks and permission failures. Keep hardware fallback and size retries distinct. | Force failures during preparation, encoding, cancellation and publication. Protect unrelated files. Keep only a completed result and clean only identifiable job-owned leftovers. |
| Keyboard and visibility | Route Space to focused controls first. Make destructive group actions explicit. Keep focus visible, explain disabled actions and show which layers are outside the trim. | Test focused buttons, fields, menus, playback background, Ctrl+Z on both layouts, Escape, reduced motion, accessible names and control-only hover and click. |
| Timeline and libraries | First show excluded spans and explain Edited preview. Then prototype Fit selection and shared zoom, replacement in place and preset preview outside history. | Edit a 15 s interval inside 5 minutes at 1280 × 720 and 1600 × 900 in both themes. Preserve original times, selection, preview and export. Evaluate docking and snapping separately. |
| Performance | Profile the [existing benchmark](preview-quality.md#windows-measurements) plus scrubbing, open inspectors, long clips and 0/2/10/30 layers. Measure UI and raster p95, frame age, queue underruns, memory and seeks. | Repeat on the same hardware and build mode. Compare at least three runs. Change rebuild scope, caching or conversion only where measurements justify it. Confirm output parity. |
| Architecture | Extract export planning from [ClipEditor](../lib/src/editor/editor.dart#L1536) as a deterministic operation. Keep FFmpeg execution in the engine. Introduce a replaceable playback dependency for failures. | Test mixed projects through the editor command, including retries. Defer a new layer hierarchy until both project and preset compatibility are covered. |

## Release checks

- [ ] Existing projects open safely. A failed read or write never silently replaces the original. Recovery never posts a clip. Relink preserves edits without overwriting the destination.
- [ ] Selection and framing behavior is explicit. The recommended v6 path passes old-format, interruption, crop-only and changed-file tests.
- [ ] Numbered slow motion and fractional repeats agree with the intended source samples. Short layers have an explicit outcome. Combined crop, speed, text, sticker, effect and sound survive size retries and software fallback.
- [ ] Unsupported HDR output is prevented. Verified SDR exports retain their intended colors. Both profiles use the same checks before encoding or posting.
- [ ] Test damaged input, cancellation, low disk space and failure to decode a frame. Jobs finish or give a recoverable error. A parameter-only audio edit preserves continuity. A full library has a safe recovery path.
- [ ] Focused controls, text fields and background playback handle Space correctly. No recipe loses members without notice. Reduced motion preserves instructions.
- [ ] Verify the installed runtime and source distribution for both fresh installs and updates. Record the tested binary hashes, Windows version, graphics adapter, audio device, commands and skipped checks.

### Test baseline

Run from the repository root on Windows with Flutter dependencies installed, full FFmpeg and FFprobe on PATH for the fixtures, and the staged runtime under `build/windows/x64/ffmpeg-runtime/runtime/bin`. The final command needs a suitable D3D11 adapter. The jobs overlap, so their counts cannot be added.

```powershell
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
flutter test --no-pub --reporter expanded --dart-define=PAM_TEST_TIME_EXPORT=true --dart-define=PAM_TEST_CAPTION_EXPORT=true --dart-define=PAM_TEST_EFFECT_EXPORT=true --dart-define=PAM_TEST_SOUND_EXPORT=true test/frame_decoder_test.dart test/time_export_test.dart test/caption_export_test.dart test/sound_export_test.dart test/live_audio_test.dart
flutter test --no-pub --reporter expanded --dart-define=PAM_TEST_TIME_EXPORT=true --dart-define=PAM_TEST_GPU_PREVIEW=true test/frame_decoder_test.dart
```

At `7315a61` the analyzer reported no issues. The default suite passed 664 tests and skipped 30. The selected native and export run passed 64. The GPU-enabled decoder run passed 22. Decoder fixtures emitted H.264 warnings. One audio test logged an unavailable Windows output. None of these results establishes audible continuity or visible presentation latency. No interactive Windows editing session, real posting or release publication was performed.

The temporary probes in [Evidence](#evidence) are additional observations. The commands above run the existing suites. Persist the new assertions in the appropriate test files with the fixes. For each subsequent pull request, record the affected IDs, the failing case before the patch, the passing check afterward and any remaining device-specific verification.
