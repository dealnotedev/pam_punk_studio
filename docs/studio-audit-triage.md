# Studio audit decisions

[Implementation order and release checks](studio-remediation-plan.md) · Reviewed against `7315a61` · 16 December 2026

The audit lists 147 code and 130 UX findings after deduplication within each review. One behavior can still have several IDs across reviews. Each ID appears once below. Related IDs share an action. The counts measure the number of audit records. The 20 findings rejected by the original reviewers are excluded.

These are planning decisions. The [evidence table](studio-remediation-plan.md#evidence) distinguishes measured results from inspection. A decision to fix something does not mean every claim in the report was reproduced. All work is proposed.

| Decision | Code | UX | Total | What to do |
| --- | ---: | ---: | ---: | --- |
| Fix | 36 | 56 | 92 | Address a concrete failure or gap. Add a regression test before changing behavior. |
| Verify | 66 | 17 | 83 | Reproduce or measure first. Fix only if the result violates the expected behavior. |
| Design | 6 | 45 | 51 | Decide or prototype a change to the product. The current behavior can be intentional. |
| Keep | 2 | 8 | 10 | Preserve the current contract. Reopen only if the underlying requirement changes. |
| Maintain | 37 | 4 | 41 | Improve tests or structure when the relevant code is being changed. |
| **Total** | **147** | **130** | **277** | |

Findings link to the cited source at review time. **Bold IDs** had high or critical severity in the audit. Use the ID to search the local files `audit/code-findings.md` and `audit/ux-findings.md` for the original reasoning. The repository excludes those files locally.

## A. Safe loading, saving and recovery

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | [architecture-1](../lib/src/editor/editor.dart#L2576), [text-2](../lib/src/editor/text/caption_controller.dart#L153), **[ux-journeys-1](../lib/src/editor/editor.dart#L2576)** | Separate loading, recoverable damage and unsupported versions. Preserve the original and offer explicit local export without layers. |
| Fix | [ux-journeys-11](../lib/src/editor/editor.dart#L320) | Report unsaved snapshots on exit. A completed flush can still leave dirty projects. |
| Verify | [shell-7](../lib/src/editor/editor.dart#L302) | Simulate a stalled stop, failed write and close during a clip switch. Keep unsaved work reachable on every path. |
| Fix | [ux-feedback-4](../lib/src/editor/editor.dart#L302) | Ask before abandoning an active export or post on close. Let users keep working or cancel deliberately. |

## B. Project identity, framing and undo

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | **[architecture-2](../lib/src/editor/text/caption_store.dart#L31)**, **[ux-feedback-2](../lib/src/editor/text/caption_store.dart#L32)** | Move the project binding during explicit relink. Detect a destination with edits before changing the catalog. |
| Design | [timeline-2](../lib/src/editor/editor.dart#L288), **[ux-journeys-2](../lib/src/editor/text/caption_store.dart#L98)** | Persist committed crop and trim even for a project with no layers. The current guide promises framing only for the open clip. |
| Design | [ux-journeys-6](../lib/src/editor/editing_workspace.dart#L162), [ux-feedback-15](../lib/src/editor/editor.dart#L1225) | Unify layer, trim and crop history. Define what happens to an unconfirmed crop on navigation. |
| Fix | [text-10](../lib/src/editor/text/caption_overlay.dart#L104), [shell-10](../lib/src/editor/text/caption_controller.dart#L557), [ux-timeline-14](../lib/src/editor/editing_workspace.dart#L179) | Cancel an active gesture on Escape or teardown. Finish or cancel it exactly once before accepting history commands. |
| Verify | [text-3](../lib/src/editor/text/caption_store.dart#L94) | Round-trip extreme field values through the project and preset readers. Share bounds for cases that cannot reopen. |
| Design | [ux-journeys-13](../lib/src/gallery/highlights_gallery.dart#L1853) | Once the index is reliable, consider an edited badge in the gallery without opening every file. |

## C. Export timing and frame selection

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | [timemodel-2](../lib/src/media/video_engine.dart#L1362) | Retain source frames through time mapping. At half speed, a 120 fps recording can supply every 60 fps output frame. |
| Fix | [timemodel-1](../lib/src/media/time_filters.dart#L33) | Give disk-backed repeats absolute pass boundaries. Match the in-memory frame sequence for fractional spans. |
| Fix | [gap-frame-rate-grids-1](../lib/src/editor/text/caption_export.dart#L31) | Handle a nonempty visible interval with no sample on the output grid. Surface conflicts instead of silently dropping it. |
| Verify | [gap-frame-rate-grids-3](../lib/src/editor/text/caption_export.dart#L23), [gap-frame-rate-grids-4](../lib/src/media/frame_grid.dart#L18), [gap-frame-rate-grids-6](../lib/src/media/time_filters.dart#L51) | Compare fractional trim phases, delayed first video PTS and adjoining pass edges with audio and overlay markers. |
| Verify | [gap-frame-rate-grids-5](../lib/src/export/encoding_plan.dart#L481), [gap-frame-rate-grids-7](../lib/src/editor/time/frame_decoder.dart#L285), [gap-frame-rate-grids-8](../lib/src/editor/timeline_position.dart#L45), [gap-frame-rate-grids-9](../windows/ffmpeg/pam_preview.c#L237) | Test variable cadence, repeated indices and invalid rates with presentation timestamps. Avoid treating the nominal rate as ground truth. |
| Verify | [timemodel-5](../lib/src/media/time_filters.dart#L86) | Measure ramp pitch continuity and boundary clicks before replacing the documented windowed resampler. |
| Keep | [timemodel-6](../lib/src/editor/time/time_map.dart#L141) | Keep grouped visuals on whole-reaction time and ungrouped layers on source time. Cover both with regression tests. |
| Maintain | [timemodel-4](../lib/src/media/time_filters.dart#L13) | Share the schedule that describes passes and boundaries across the player and filter compiler. |

## D. Color and rendering

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | **[gap-export-colorimetry-alpha-1](../lib/src/media/video_engine.dart#L531)**, [ux-feedback-18](../lib/src/media/video_engine.dart#L1150) | Probe color metadata and guard unsupported compositions. A 10-bit format alone is insufficient to identify HDR. |
| Verify | [gap-export-colorimetry-alpha-2](../windows/ffmpeg/pam_surface.h#L203), [gap-export-colorimetry-alpha-3](../lib/src/media/video_overlay.dart#L129), [gap-export-colorimetry-alpha-4](../windows/ffmpeg/pam_surface.h#L143) | Compare untagged, full-range and translucent-edge samples on CPU, GPU and decoded output. Check tags and pixels separately. |
| Verify | [native-9](../windows/ffmpeg/pam_preview.c#L177) | Add mirrored and rotated display matrices. Compare asymmetric corner markers before changing orientation code. |
| Verify | [text-1](../lib/src/editor/text/caption_art.dart#L206), [text-6](../lib/src/editor/text/caption_text.dart#L8), [text-7](../lib/src/editor/text/caption_art.dart#L226), [visuals-1](../lib/src/editor/text/caption_export.dart#L136), [visuals-11](../shaders/studio_effects.frag#L64) | Use goldens for shadows, ambiguous emoji symbols, mixed direction, effect sampling and scanlines at different sizes. |
| Fix | [text-8](../lib/src/editor/text/caption_colors.dart#L51) | Show transparent as transparent in the caption palette. |
| Design | [visuals-9](../lib/src/editor/stickers/sticker_image.dart#L110) | Decide how to interpret very short GIF frame delays. Keep preview and export identical. |

## E. FFmpeg distribution

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | **[native-1](../windows/ffmpeg/build-runtime.sh#L42)** | Review the actual loaded dependency chain and isolate the preview build from the GPL encoder build before distribution. |
| Verify | [tests-2](../docs/windows-releases.md#L10) | Inspect published archives, matching sources and notices. A build script alone cannot establish what was distributed. |
| Maintain | [native-6](../windows/ffmpeg/prepare-runtime.cmake#L133) | Pin tool inputs and invalidate the preview DLL separately from the full FFmpeg build where possible. |

## F. Playback and live sound

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | [native-2](../windows/ffmpeg/pam_preview.c#L351) | Give damaged data, device failure, EOF and I/O failure different outcomes. Limit consecutive retries. |
| Verify | [realtime-3](../lib/src/editor/time/preview_image.dart#L13) | Inject failed or missing image completion. Verify recovery and disposal of a late frame even though drawing already resets in finally. |
| Fix | **[performance-2](../lib/src/editor/time/live_audio.dart#L194)** | Update cue parameters without restarting linear source audio. Test the separate paged path for time edits. |
| Verify | [realtime-9](../lib/src/editor/time/live_audio_worker.dart#L43), [realtime-11](../lib/src/editor/time/time_preview.dart#L395) | Crash a worker, switch clips and force CPU fallback while paused in reverse. Reject stale results and test recovery. |
| Verify | **[gap-frame-rate-grids-2](../lib/src/editor/time/frame_decoder.dart#L281)**, [native-7](../lib/src/editor/time/frame_decoder.dart#L319) | Count seeks, reopens and scaled frames per forward VFR gap. Preserve preceding-frame behavior after seeks. |
| Verify | [native-5](../windows/ffmpeg/pam_surface.h#L241), [native-10](../windows/ffmpeg/pam_preview.c#L67) | Stress shared texture ownership across adapters, pauses and resizes before adding synchronization or changing DXGI factories. |
| Verify | [native-4](../lib/src/editor/time/frame_decoder.dart#L234), [realtime-10](../lib/src/editor/time/frame_decoder.dart#L37) | Separate format changes from capacity-only updates. Trace texture reallocations and memory on pause and resume. |
| Verify | [native-11](../lib/src/editor/preview_resolution.dart#L79), [performance-3](../lib/src/editor/time/time_preview.dart#L321), [ux-feedback-11](../lib/src/editor/preview_monitor.dart#L79) | Track deadline misses and UI work separately. Only change quality thresholds if the trace shows oscillation or false downgrades. |
| Verify | [performance-6](../lib/src/editor/time/time_preview.dart#L341), [realtime-1](../lib/src/editor/time/time_preview.dart#L368), [realtime-2](../lib/src/editor/time/time_preview.dart#L306), [realtime-4](../lib/src/editor/time/frame_decoder.dart#L352), [ux-feedback-27](../lib/src/editor/time/time_preview.dart#L234) | Measure frame age during scrubbing, loop latency, overlay skew and first-frame wait. Retain cancellation of stale work. |
| Verify | [sound-3](../lib/src/editor/sounds/sound_preview.dart#L63), [realtime-6](../lib/src/platform/windows/windows_pcm_output.dart#L18), [realtime-7](../lib/src/editor/time/live_audio_worker.dart#L233) | Record real device underruns, audition jitter and long-run clock drift before changing buffer size or output backend. |
| Design | [sound-2](../lib/src/media/audio_mix.dart#L66), [sound-7](../lib/src/editor/sounds/sound_preview.dart#L41), [ux-tools-30](../lib/src/editor/sounds/sound_inspector.dart#L93) | Decide fade and duck interaction and hover audition during playback. Explain the current level reduction first. |
| Fix | [conventions-11](../lib/src/editor/source_player.dart#L93), [ux-feedback-7](../lib/src/editor/source_player.dart#L93), [ux-feedback-10](../lib/src/editor/sounds/sound_preview.dart#L41), [ux-copy-13](../lib/src/editor/time/live_audio_worker.dart#L217) | Distinguish missing device, muted preview and decode failure. Offer retry and retain usable actions. |

## G. Libraries and presets

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | **[sound-1](../lib/src/editor/sounds/sound_library.dart#L135)**, [visuals-7](../lib/src/editor/stickers/sticker_library.dart#L240), [ux-tools-4](../lib/src/editor/sounds/sound_library.dart#L146) | Add safe removal and quota recovery. Block deletion of referenced data until it can be replaced or restored. |
| Fix | [visuals-2](../lib/src/editor/stickers/sticker_library.dart#L269) | Evict unreferenced decoded stickers within a clip. Preserve active painters, undo, pending exports and on-disk imports. |
| Verify | [visuals-6](../lib/src/editor/stickers/sticker_library.dart#L264) | Measure same-asset reuse on clip switches before extending retention. |
| Fix | [sound-5](../lib/src/editor/editor.dart#L896), [ux-tools-21](../lib/src/editor/editor.dart#L1062) | Plan the complete recipe before insertion. Show affected members when the remaining range is too short. |
| Fix | [sound-8](../lib/src/editor/fun/fun_library.dart#L119), [sound-10](../lib/src/editor/sounds/sound_library.dart#L75), [visuals-8](../lib/src/editor/stickers/sticker_library.dart#L100), [ux-feedback-12](../lib/src/editor/editor.dart#L1315), [ux-feedback-25](../lib/src/editor/editor.dart#L1098) | Keep built-ins usable through library errors. Distinguish future formats from corrupt or temporarily unavailable indexes and offer retry. |
| Verify | [sound-4](../lib/src/editor/fun/fun_library.dart#L163), [sound-11](../lib/src/editor/sounds/sound_library.dart#L75), [sound-12](../lib/src/editor/sounds/sound_library.dart#L138) | Test unknown preset fields, deterministic import ordering and crash leftovers. Preserve unreadable indexes and active jobs. |
| Keep | [sound-9](../lib/src/editor/sounds/sound_library.dart#L181) | Keep strict import decoding until there is a validated repair path. Report why a file was refused. |
| Fix | [ux-feedback-8](../lib/src/editor/text/layer_tracks.dart#L24), [ux-copy-25](../lib/src/editor/editor.dart#L1073) | Name missing dependencies and the affected layer. Support locating or restoring them without guessing. |
| Design | **[ux-tools-1](../lib/src/editor/sounds/preset_tile.dart#L70)**, **[ux-tools-3](../lib/src/editor/stickers/sticker_browser.dart#L99)**, [ux-tools-16](../lib/src/editor/fun/fun_library.dart#L151) | Prototype preset audition outside history, replacing media in place and updating a saved preset as separate commands. |
| Design | [ux-tools-15](../lib/src/editor/sounds/fun_panel.dart#L382), [ux-tools-6](../lib/src/editor/editor.dart#L883), [ux-tools-11](../lib/src/editor/sounds/sound_browser.dart#L216), [ux-tools-18](../lib/src/editor/time/time_drawer.dart#L164) | Evaluate preset discovery, multi-import, search, favorites and links between libraries after recovery works. |

## H. Export lifecycle and errors

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | [timemodel-3](../lib/src/media/time_filters.dart#L24), [export-1](../lib/src/media/video_engine.dart#L890), [ux-feedback-19](../lib/src/export/export_session.dart#L122) | Preflight the working volume, track job-owned files and recover stale jobs. Keep final publication safe across volumes. |
| Fix | [export-5](../lib/src/media/video_engine.dart#L1001), [ux-feedback-5](../lib/src/app/ui/localized_failure.dart#L22), [ux-feedback-17](../lib/src/editor/editor.dart#L1643), [ux-copy-3](../lib/src/export/export_panel.dart#L82) | Separate retryable hardware failures from invalid graphs, storage and permissions. Show the failing clip and actionable choices. |
| Verify | [export-6](../lib/src/editor/text/caption_export.dart#L49), [export-9](../lib/src/export/export_session.dart#L128), [export-10](../lib/src/media/video_engine.dart#L1440) | Stress many inputs, cancel during publication and terminate a disposable editor process. Check the final file, children and temporary files. |
| Fix | [export-3](../lib/src/media/video_engine.dart#L895), [ux-feedback-20](../lib/src/export/export_result_sheet.dart#L322), [ux-feedback-22](../lib/src/export/export_panel.dart#L64) | Show the current phase during preparation, detection, encoding and retries. Use indeterminate progress until totals are reliable. |
| Fix | [ux-journeys-8](../lib/src/export/export_drawer.dart#L230), [ux-copy-5](../lib/l10n/app_en.arb#L853) | Show the actual output duration and composition or clearly identify the source thumbnail. Use consistent source and result labels. |
| Verify | [ux-visual-18](../lib/src/tiktok/post_form.dart#L367), [ux-feedback-6](../lib/src/export/export_result_sheet.dart#L195), [ux-feedback-23](../lib/src/editor/editor.dart#L2106) | Test disabled posting, Escape in progress UI and repeated effect failures. Keep a reason visible when actions are unavailable. |
| Design | [ux-journeys-9](../lib/src/editor/editor.dart#L1350), [ux-journeys-16](../lib/src/export/export_result_sheet.dart#L143), [ux-feedback-21](../lib/src/export/export_result_sheet.dart#L409) | Evaluate earlier budget estimates, optional file review before posting and final file details. Preserve explicit posting consent. |
| Maintain | [tests-3](../lib/src/editor/editor.dart#L1532), [export-4](../lib/src/media/video_engine.dart#L913), [export-8](../lib/src/media/video_engine.dart#L1082) | Extract export planning from the widget and exercise actual stream indices, crop, time, overlays, effects and audio together. |

## I. Focus, actions and accessibility

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | [conventions-1](../lib/src/editor/editor.dart#L1597), [ux-visual-12](../lib/src/editor/editor.dart#L1597) | Make Space activate the focused control once. Keep playback on the background and ordinary typing in text fields. |
| Fix | [conventions-13](../lib/src/editor/time/time_tile.dart#L62), [ux-journeys-21](../lib/src/editor/clip_workspace.dart#L104), [ux-visual-1](../lib/src/app/ui/ripple_icon.dart#L34), [ux-visual-11](../lib/src/editor/editor.dart#L1959), [ux-visual-28](../lib/src/editor/editing_workspace.dart#L343) | Move focus into a new palette or export drawer and back on dismissal. Announce the region and show focus in both themes. |
| Fix | [conventions-9](../lib/src/editor/text/caption_inspector.dart#L212), [ux-tools-27](../lib/src/editor/sounds/preset_tile.dart#L53), [ux-visual-22](../lib/src/editor/time/time_drawer.dart#L174), [ux-visual-33](../lib/src/editor/stickers/sticker_browser.dart#L361) | Expose toggle state, preset contents and static hints with reduced motion. Offer keyboard equivalents for hover previews. |
| Fix | [ux-visual-2](../lib/src/editor/preview_playback_controls.dart#L111), [ux-visual-14](../lib/src/editor/crop_controls.dart#L81) | Keep playback reachable when paused. Focus crop repositioning and explain confirmation and cancellation. |
| Fix | [shell-12](../lib/src/editor/editor.dart#L1108), [ux-copy-27](../lib/src/editor/editor.dart#L1110) | Use the shared beveled dialog and branded controls for preset deletion. Review the layer count control separately. |
| Fix | [ux-timeline-4](../lib/src/editor/editing_timeline.dart#L299), [ux-visual-30](../lib/src/editor/group_actions.dart#L143), [ux-copy-1](../lib/src/editor/group_actions.dart#L130) | Make group deletion distinct from ungrouping. Name the target, separate destructive actions and provide one-step undo. |
| Fix | [ux-timeline-19](../lib/src/editor/text/caption_timeline.dart#L254), [ux-visual-19](../lib/src/editor/editor.dart#L968), [ux-copy-2](../lib/src/editor/editor.dart#L1084) | Explain collisions with the actual conflicting interval and distinguish invalid preset insertion from overlap. |
| Fix | [ux-timeline-23](../lib/src/editor/text/caption_drawer.dart#L332) | Extend keyboard layout fallback to supported shortcuts without intercepting text composition. |
| Design | [conventions-3](../lib/src/editor/text/layer_slider.dart#L62), [conventions-16](../lib/src/editor/editing_workspace.dart#L210), [ux-timeline-12](../lib/src/editor/text/caption_timeline.dart#L486), [ux-timeline-13](../lib/src/editor/editor.dart#L1594), [ux-timeline-20](../lib/src/editor/text/caption_overlay.dart#L136), [ux-timeline-33](../lib/src/editor/text/caption_timeline.dart#L459), [ux-tools-7](../lib/src/editor/text/layer_slider.dart#L62), [ux-visual-4](../lib/src/editor/editing_workspace.dart#L201) | Prototype keyboard navigation, meaningful slider steps, editable values, layer shortcuts and accessible resizing. |
| Design | [ux-timeline-21](../lib/src/app/ui/punk_toggle.dart#L28), [ux-visual-7](../lib/src/editor/text/layer_tracks.dart#L334), [ux-visual-8](../lib/src/editor/editing_timeline.dart#L303) | Make grouping controls easier to find and name. Increase the control itself if needed and leave its row passive. |
| Verify | [ux-visual-15](../lib/src/editor/text/layer_tracks.dart#L24), [ux-visual-21](../lib/src/editor/timeline_timecodes.dart#L281), [ux-visual-24](../lib/src/editor/preview_speed_control.dart#L66), [ux-visual-31](../lib/src/editor/editing_timeline.dart#L173) | Check contrast, text scaling, font inheritance and selected states against both themes at actual sizes. |

## J. Timeline and editing

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | **[ux-timeline-2](../lib/src/editor/editor.dart#L2068)**, [ux-journeys-15](../lib/src/editor/editor.dart#L2322) | Explain which clock is displayed and why editing is locked. Offer a direct return to the paused source frame. |
| Fix | [ux-journeys-3](../lib/src/editor/editing_timeline.dart#L142), [ux-visual-5](../lib/src/editor/text/caption_timeline.dart#L640) | Mark the selected span and layers excluded by trim on the same scale as the filmstrip. Preserve off-trim edits. |
| Fix | [ux-timeline-35](../lib/src/editor/sounds/sound_inspector.dart#L292) | Match the waveform cursor to the actual operation on the body and edges. |
| Verify | [text-9](../lib/src/editor/text/caption_overlay.dart#L139), [ux-timeline-6](../lib/src/editor/text/caption_overlay.dart#L330), [ux-timeline-7](../lib/src/editor/text/caption_overlay.dart#L232), [ux-timeline-34](../lib/src/editor/text/caption_overlay.dart#L138) | Measure single-click latency and reproduce selection under overlaps or entry motion. Retain double-click editing. |
| Verify | [ux-timeline-11](../lib/src/editor/text/caption_timeline.dart#L332), [ux-timeline-10](../lib/src/editor/text/caption_timeline.dart#L363), [ux-timeline-29](../lib/src/editor/text/layer_tracks.dart#L206) | Test endpoint drags and scrollbar overlap at both ends of a short selection and at high DPI. |
| Verify | [ux-journeys-17](../lib/src/editor/editor.dart#L1214), [ux-tools-24](../lib/src/editor/text/caption_inspector.dart#L349) | Exercise abandoned sample text and each reset command. Explain the affected fields before changing defaults. |
| Design | **[ux-timeline-1](../lib/src/editor/text/layer_tracks.dart#L181)**, [ux-timeline-26](../lib/src/editor/clip_timeline.dart#L596), [ux-timeline-27](../lib/src/editor/text/caption_timeline.dart#L617) | Fit the selection on a common time axis with zoom, adaptive ticks and a gesture readout. |
| Design | [ux-timeline-3](../lib/src/editor/text/caption_timeline.dart#L289), [ux-timeline-9](../lib/src/editor/text/caption_overlay.dart#L300), [ux-timeline-25](../lib/src/editor/editor.dart#L2175), [ux-tools-19](../lib/src/editor/effects/effect_drawer.dart#L301) | Prototype optional snapping, canvas guides and zoom focus placement. Decide how to display layers during crop repositioning. |
| Design | [ux-journeys-19](../lib/src/editor/text/caption_timeline.dart#L558), [ux-tools-2](../lib/src/editor/editing_workspace.dart#L280), [ux-tools-12](../lib/src/editor/stickers/sticker_browser.dart#L47), [ux-tools-14](../lib/src/editor/sounds/fun_panel.dart#L287), [ux-tools-25](../lib/src/editor/editor.dart#L1412), [ux-tools-29](../lib/src/editor/editor.dart#L1047), [ux-visual-3](../lib/src/editor/editing_workspace.dart#L273) | Keep controls clear of the transport, retain inspector context and evaluate a docked palette on wide windows. |
| Design | [ux-tools-13](../lib/src/editor/text/caption_inspector.dart#L335), [ux-tools-20](../lib/src/editor/text/caption_inspector.dart#L441), [ux-tools-22](../lib/src/editor/sounds/sound_inspector.dart#L347), [ux-tools-26](../lib/src/editor/effects/effect_drawer.dart#L424), [ux-copy-11](../lib/src/editor/text/caption_inspector.dart#L407) | Review opacity labels, motion duration, sound timing groups and duration shortcuts in real editing tasks. |
| Keep | [ux-timeline-8](../lib/src/editor/editor.dart#L2215), [ux-timeline-22](../lib/src/editor/text/layer_tracks.dart#L364), [ux-timeline-31](../lib/src/editor/editing_timeline.dart#L372), [ux-timeline-32](../lib/src/editor/group_actions.dart#L74) | Retain empty-canvas playback, icon and bar selection, read-only playhead and separate grouping checks. Improve discoverability. |
| Keep | [ux-journeys-7](../lib/src/app/desktop_header.dart#L202), [ux-visual-9](../lib/src/editor/editing_timeline.dart#L330), [ux-visual-17](../lib/src/editor/editing_timeline.dart#L138), [ux-feedback-16](../lib/src/editor/editor.dart#L1621) | Keep Done in the title bar, the compact toolbar, clean empty timeline and video-only drops. Protect unsaved work during switches. |
| Maintain | [timeline-5](../lib/src/editor/clip_timeline.dart#L139) | Use one precise time-to-pixel transform for filmstrip, trim and layer tracks before adding zoom. |

## K. Language and presentation

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | [conventions-7](../lib/src/editor/effects/effect_drawer.dart#L451), [ux-visual-25](../lib/src/editor/text/caption_timeline.dart#L621), [ux-copy-17](../lib/src/editor/sounds/preset_tile.dart#L30), [ux-copy-23](../lib/src/app/ui/timecode.dart#L20), [ux-copy-28](../lib/l10n/app_en.arb#L140) | Use shared formatters with intentional precision, exact edit round trips and accurate byte limits. |
| Fix | [ux-tools-10](../lib/src/editor/sounds/fun_panel.dart#L170), [ux-visual-23](../lib/src/editor/text/caption_drawer.dart#L565), [ux-visual-26](../lib/src/editor/text/layer_tracks.dart#L23), [ux-visual-32](../lib/src/editor/editing_timeline.dart#L300), [ux-copy-8](../lib/src/editor/sounds/fun_panel.dart#L133), [ux-copy-20](../lib/src/editor/editing_timeline.dart#L319) | Clarify group and tool labels, shortcuts and action placement. Use original glyphs where different actions need distinction. |
| Verify | [native-12](../lib/src/editor/preview_quality_control.dart#L45), [conventions-17](../lib/src/editor/preview_quality_control.dart#L36) | Check the displayed quality limit on non-widescreen sources. Explain the long-edge cap separately from actual resolution. |
| Verify | [shell-15](../lib/src/app/app_settings.dart#L161) | Simulate unavailable settings storage. Surface unsaved quality preferences and test retry. |
| Design | [ux-copy-7](../lib/l10n/app_en.arb#L99), [ux-copy-29](../lib/src/editor/editor.dart#L860) | Test clearer terminology and file filters with first-time users. |
| Maintain | [conventions-4](../lib/src/editor/effects/effect_kind.dart#L5), [conventions-6](../lib/src/editor/text/caption_timeline.dart#L428), [conventions-14](../lib/src/editor/sounds/sound_browser.dart#L196), [ux-copy-15](../lib/src/editor/effects/effect_kind.dart#L5), [ux-copy-16](../lib/src/editor/sounds/fun_panel.dart#L264), [ux-copy-18](../lib/src/editor/text/layer_slider.dart#L88), [ux-copy-19](../lib/src/editor/effects/effect_drawer.dart#L164) | Use complete English messages and stable content IDs. Keep user-edited titles. Test long labels without adding translation scope. |

## L. Performance and diagnostics

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Verify | [architecture-10](../lib/src/editor/editor.dart#L278), [performance-1](../lib/src/editor/editor.dart#L1969), [performance-15](../lib/src/editor/editor.dart#L1399), [shell-6](../lib/src/editor/editor.dart#L989) | Count builds and subscriptions during playback and parameter drags. Isolate the changing playhead and reuse subscriptions where traces warrant it. |
| Verify | [native-3](../lib/src/gallery/gallery_hover_playback.dart#L297), [native-8](../windows/ffmpeg/pam_surface.h#L228), [performance-12](../lib/src/editor/timeline_frame_reader.dart#L40) | Measure gallery startup, view allocation and image conversion before adding caches or changing formats. |
| Verify | [sound-13](../lib/src/media/audio_mix.dart#L194), [sound-14](../lib/src/editor/sounds/sound_drawer.dart#L115), [visuals-5](../lib/src/editor/stickers/sticker_browser.dart#L373) | Profile large mixes, open sound grids and animated tiles. Limit work on the UI isolate where a trace identifies it. |
| Verify | [export-2](../lib/src/media/video_engine.dart#L936) | Compare short and continuous effects with a clean export. Distinguish CPU filtering from availability of GPU encoding. |
| Fix | [timeline-4](../lib/src/media/timeline_thumbnails.dart#L82) | Record thumbnail decode failures once per batch and retain usable thumbnails without repeated alerts. |

## M. Tests and release tooling

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Fix | [native-15](../test/frame_decoder_test.dart#L33), [tests-4](../.github/workflows/pages.yml#L3), [tests-8](../test/frame_decoder_test.dart#L20) | Add a Windows test workflow with explicit switches and a staged native runtime. Track skipped cases and separate GPU requirements. |
| Fix | [conventions-2](../lib/src/editor/text/caption_drawer.dart#L42), [shell-9](../lib/src/editor/editor.dart#L109) | Exercise shipped insert and inspect modes and the editor session. Cover failures, switching and export before removing obsolete modes. |
| Verify | [tests-5](../test/live_audio_test.dart#L390), [tests-7](../lib/src/editor/time/linear_pcm.dart#L45), [tests-14](../test/frame_decoder_test.dart#L365) | Use deterministic output, page and clock doubles for failures and repeated callbacks. Keep integration tests for real codecs. |
| Maintain | [tests-6](../test/caption_drawer_test.dart#L22), [tests-15](../test/caption_timeline_test.dart#L251) | Consolidate fixture builders and runtime paths. Locate controls by semantics or measured bounds. |
| Maintain | [conventions-18](../docs/ui-components.md#L13), [tests-10](../docs/studio-implementation-plan.md#L41), [tests-11](../docs/ffmpeg-build-research.md#L52) | Label historical research, refresh references and document current keyboard and shared control contracts. |
| Verify | [tests-9](../tools/studio_lab/README.md#L33), [tests-12](../tools/studio_lab/results/environment.json#L1), [tests-13](../tool/preview_benchmark.dart#L4) | Check benchmark output isolation, release identity and test discovery before moving the lab or changing stored results. |

## N. Architecture and shared code

| Decision | Audit IDs | Action or reason |
| --- | --- | --- |
| Maintain | [architecture-4](../lib/src/editor/editor.dart#L119), [architecture-12](../lib/src/editor/time/time_preview.dart#L130), [realtime-12](../lib/src/editor/time/time_preview.dart#L93), [realtime-13](../lib/src/editor/time/frame_decoder.dart#L472), [realtime-14](../lib/src/editor/time/frame_decoder.dart#L209), [realtime-15](../lib/src/editor/time/live_audio_worker.dart#L160), [shell-11](../lib/src/app/desktop_header.dart#L32) | Move playback state, transport and lifecycle ownership behind testable operations as fixes touch them. Preserve error details. |
| Maintain | [architecture-5](../lib/src/editor/text/caption.dart#L107), [architecture-6](../lib/src/editor/fun/fun_library.dart#L163), [architecture-9](../lib/src/editor/text/caption_store.dart#L22) | Centralize compatible codecs and safe writes. Evaluate separate layer types after migration tests cover both save formats. |
| Maintain | [architecture-7](../lib/src/export/export_result_sheet.dart#L18), [architecture-8](../lib/src/editor/time/time_drawer.dart#L191), [conventions-8](../lib/src/editor/time/time_rate.dart#L94), [shell-13](../lib/src/editor/editor.dart#L224), [visuals-12](../lib/src/editor/stickers/sticker_browser.dart#L228) | Extract common controls and remove dependency cycles incrementally. Preserve wrapping, compact sizes and tool-specific behavior. |
| Maintain | [architecture-13](../lib/src/editor/observable_value.dart#L25), [architecture-14](../lib/src/editor/text/caption_art.dart#L265), [architecture-17](../lib/src/editor/text/caption_controller.dart#L57), [sound-16](../lib/src/editor/sounds/sound_browser.dart#L199), [performance-17](../lib/src/editor/time/time_preview.dart#L136), [text-11](../lib/src/editor/text/caption_controller.dart#L216) | Replace ambiguous results, magic categories and duplicate rules where touched. Test art independently of chrome and verify usage before deleting code. |
| Maintain | [visuals-4](../windows/ffmpeg/vf_pamfx.c#L176), [export-11](../lib/src/media/video_engine.dart#L253) | Document effect parameter order with a parity test. Split encoding responsibilities along tested operations. |
