# Text, Stickers and Fun on a shared timeline

December 15, 2026 · Windows x64 · Intel Core i7-13700K · Dart VM 3.13.1

**Start with an immutable, ordered list of layers.** Using a time index saved about 1.24 µs per seek in the largest sparse case. A linear scan took 2.42 µs per seek even with 64 simultaneous objects. This leaves little reason to add an index in the first release. The more significant issue was synchronization. Rounding the player timestamp the wrong way put one third of observed fractional-rate samples a frame behind.

## Reproduce

Use the repository root and the project's resolved Dart dependencies. The first three commands need only the Dart VM. The last two read the FFmpeg 9.1 binaries from the Windows Release build. The optional clock test also loads its libmpv DLL. These commands use generated, silent video under `build/studio_lab/timeline`.

```powershell
dart analyze tools/studio_lab/timeline
dart tools/studio_lab/timeline/check.dart
dart tools/studio_lab/timeline/measure.dart
dart tools/studio_lab/timeline/probe.dart
dart tools/studio_lab/timeline/probe.dart --clock
```

The [model](../tools/studio_lab/timeline/scene.dart) imports the existing [export planner](../lib/src/export/encoding_plan.dart). The [checks](../tools/studio_lab/timeline/check.dart) compare two samplers at 456 output timestamps, including reverse seeks, at 24, 30, 60, 24000/1001, 30000/1001 and 60000/1001 fps. They verify layer identity, order, visibility, center, width and angle. A separate check compares frame 215001 with the editor's [frame step](../lib/src/editor/timeline_position.dart). The samples describe drawing commands. The experiment does not compare rendered pixels.

## What the preset saves

The example inserts a sticker at the playhead, then a caption 100 ms later. The sticker lasts 1.2 s. The caption lasts 1 s. Each scales from half size and turns into place over 200 ms. Both remain independent layers. Editing the caption preserves the sticker. Undo can return to the inserted pair, then to the previous scene. The checks serialize the edited scene to versioned JSON and reload it. They reject duplicate layer IDs and unknown versions.

The model stores source microseconds in half-open intervals `[startUs, endUs)`. Trimming into a layer preserves its animation phase. Extending the selection can restore previously hidden layers. A layer whose entire interval falls between output ticks has no visible frame. The production editor should snap timing handles to the chosen output grid and flag an empty interval when the profile changes.

This example uses a group prefix in the layer IDs. Production should save the group ID, recipe version and expanded children, including any audio cues, independently of the preset library. Store source identity, font and asset references alongside the scene. Use a single undo operation per insertion or drag. Keep a frozen snapshot for the entire export, including retries. Before passing a saved project to an encoder, validate asset references and schema limits. The lab only reloads its own JSON. Freeze and replay require a separate mapping between output time and source time.

## Mapping the canvas

Keep the canvas format in the project. The [current editor](../lib/src/editor/editor.dart#L1165-L1181) applies a TikTok crop only while the export panel is open. Closing that panel during editing would change the canvas under a placed sticker. The [preview viewport](../lib/src/editor/preview_viewport.dart) already centers the cropped video. Put the object painting and hit testing in a clipped sibling above the video and below playback controls. Let taps on empty space reach playback.

| Measured geometry for a 3840 × 2160 source | Result |
| --- | --- |
| Exact 9:16 display crop using `TikTokCrop.sourceSize` | 1206 × 2144 at x = 1317 and y = 8 |
| Visible canvas in a 600 × 536 preview | 301.5 × 536 starting at x = 149.25 |
| Same preview with a square crop | 536 × 536 starting at x = 32 |
| Full 16:9 image in the same preview | 600 × 337.5 starting at y = 99.25 |

Save the layer center as fractions of visible canvas width and height. Store width relative to canvas width and recover height from intrinsic aspect ratio. Rotate in pixels about the center. On pointer input, reject the outer bars, undo the rotation, then check bounds in reverse paint order. This makes overlapping layers selectable at both preview and export scale. The lab checks rectangular bounds. Transparent holes need an alpha mask or a separate layer picker.

Use the displayed dimensions from [VideoInfo](../lib/src/media/video_engine.dart#L13-L47) after rotation and pixel aspect correction. The [export filter](../lib/src/media/video_engine.dart#L1263-L1307) handles odd crop offsets explicitly. A final integration test should include rotated and anamorphic input, a narrow padded source and a resized window. The lab only evaluates display coordinates and square-pixel output.

## Output timing

Let the output rate be `n/d`. For nonnegative durations, the tested video stream had `round(durationUs × n / (1,000,000 × d))` frames. Sample frame `i` at `inUs + round(i × 1,000,000 × d / n)`. Keeping integer arithmetic until the final division avoids accumulating per-frame rounding error. A loop that simply tests whether the timestamp is below the trim duration can add a frame.

The [probe](../tools/studio_lab/timeline/probe.dart) created a 160 × 90, 60000/1001 fps HEVC source and mirrored the editor's pre-roll, `setpts`, `fps`, `trim`, `-fps_mode cfr` and `-t` settings. Each export started at 0.103993 s. The test used x265 ultrafast with one pool thread and one frame thread to keep it small. All 323 decoded frame timestamps across eight exports matched the model to the nearest microsecond.

| Output fps | Duration in µs | Decoded frame counts in order |
| --- | --- | --- |
| 60000/1001 | 1,001,000 / 1,009,341 / 1,009,342 | 60 / 60 / 61 |
| 30000/1001 | 1,001,000 / 1,017,683 / 1,017,684 | 30 / 30 / 31 |
| 24 | 1,062,499 / 1,062,500 | 25 / 26 |

The model accepts integer and fraction strings from `ExportPlan.frameRateArgument`. A production adapter must also handle uncommon decimal rates. Constrain effects to actual output frames if a short or damaged input ends early. Add coverage for variable frame rates, near-EOF trims and hardware encoders before relying on the count prediction.

## Playback clock

The pinned [media_kit revision](../pubspec.lock#L376-L384) observes [mpv time-pos](https://github.com/media-kit/media-kit/blob/7762e2cf540d6f14e7b1fe8f4e62e0680cb5f48f/media_kit/lib/src/player/native/player/real.dart#L2466-L2500), [truncates seconds to integer microseconds](https://github.com/media-kit/media-kit/blob/7762e2cf540d6f14e7b1fe8f4e62e0680cb5f48f/media_kit/lib/src/player/native/player/real.dart#L1573-L1582) and [suppresses adjacent duplicates](https://github.com/media-kit/media-kit/blob/7762e2cf540d6f14e7b1fe8f4e62e0680cb5f48f/media_kit/lib/src/player/platform_player.dart#L45-L58). The [mpv binding](https://github.com/media-kit/media-kit/blob/7762e2cf540d6f14e7b1fe8f4e62e0680cb5f48f/media_kit/lib/generated/libmpv/bindings.dart#L1084-L1089) documents that property events can be coalesced.

The optional probe uses the actual Dart `Player.stream.position` with `vid=auto`, `vo=null`, no audio, 1× speed and no Flutter surface. The table covers the middle 2.5 s of each three-second synthetic file. Gaps use a monotonic wall clock. Tick comparisons use the same input and output rate, aligned at zero.

| Source fps | Events | Gap p50 / p95 / max in ms | Previous-frame selections using strict floor | With 1 µs tolerance |
| --- | ---: | --- | ---: | ---: |
| 60000/1001 | 150 | 16.551 / 17.639 / 18.474 | 50 | 0 |
| 30000/1001 | 75 | 33.386 / 34.541 / 34.694 | 25 | 0 |

For instance, the first 60000/1001 tick is 16,683.333… µs. The second is 33,366.666… µs. A truncated report of 33,366 µs falls just short of the rounded second tick at 33,367. Apply the one-microsecond tolerance **only when converting native player positions to frame indices**. Exact editor and export positions keep strict boundaries. Sample the selected tick with unchanged layer bounds. Preserve the editor's [precise seek target](../lib/src/editor/editor_view_model.dart#L401-L407) because [native seek](https://github.com/media-kit/media-kit/blob/7762e2cf540d6f14e7b1fe8f4e62e0680cb5f48f/media_kit/lib/src/player/native/player/real.dart#L712-L729) uses whole milliseconds.

During playback, drive a repaint from the latest media position. Repaint only on a changed output tick or an edit. If real playback shows gaps, test limited interpolation with the playback rate and reset it on pause, seek, buffering or rate changes. Verify with visible frame numbers and an overlay that alternates every tick. Capture the actual Windows surface at 1× and 0.5× under load with audio. This probe measures Dart notifications only. It cannot show whether the corresponding texture had reached the display or which source image survived frame-rate conversion.

**Clock test limitation.** In standalone headless runs both JIT and AOT processes initially crashed inside `mpv_terminate_destroy` after the measurements, during the [delayed native cleanup](https://github.com/media-kit/media-kit/blob/7762e2cf540d6f14e7b1fe8f4e62e0680cb5f48f/media_kit/lib/src/player/native/player/real.dart#L97-L122). The default probe never opens a player. The optional standalone `--clock` command stops playback, awaits Dart disposal, removes its generated files and exits before the five-second native timer fires. It therefore excludes teardown. Investigate teardown separately in the Windows runner. No application crash was established by this test.

## Sampling cost

The [benchmark](../tools/studio_lab/timeline/measure.dart) visits 3,596 ticks of a one-minute 60000/1001 project with a coprime stride of 107. Each strategy warms up for five batches and then alternates order over 11 measured batches. Each row reports the median of the batch averages in **microseconds per seek**. Output counts and transform checksums must match. Timing includes sampling, allocating draw records and reading their fields. It excludes index construction, layout, decoding, rasterization and presentation.

| Layers | Visible span each | Full scan µs | 500 ms bins µs | Draws per batch |
| ---: | ---: | ---: | ---: | ---: |
| 8 | 2 s | 0.081 | 0.061 | 959 |
| 64 | 2 s | 0.199 | 0.071 | 7,672 |
| 512 | 2 s | 1.641 | 0.402 | 61,374 |
| 64 | 60 s | 2.420 | 2.578 | 230,144 |

These small timings vary with JIT warmup and CPU scheduling. A time index helps sparse scenes but duplicates references for long layers and must be rebuilt after timing edits. Keep the linear sampler until a profile of real projects shows a need for the index.
