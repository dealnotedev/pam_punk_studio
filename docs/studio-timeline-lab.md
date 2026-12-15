# Text, Stickers and Fun on a shared timeline

December 15, 2026 · Windows x64 · Intel Core i7-13700K · Dart VM 3.13.1

**Start with an immutable, ordered list of layers.** Using a time index saved about 1.24 µs per seek in the largest sparse case. A linear scan took 2.42 µs per seek even with 64 simultaneous objects. This leaves little reason to add an index in the first release. Synchronization had a larger impact. The earlier player reported one third of sampled fractional-rate timestamps just before their intended frame boundaries.

## Reproduce

Use the repository root and the project's resolved Dart dependencies. The first three commands need only the Dart VM. The last two use FFmpeg and FFprobe from the Windows Release build to generate and inspect silent video under `build/studio_lab/timeline`. The `--clock` option adds source timestamp and frame-step checks to the trim tests.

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

The [editor player](../lib/src/editor/source_player.dart) uses [PlaybackClock](../lib/src/editor/time/playback_clock.dart) for both ordinary playback and time edits. It calculates positions from frame indices. The [timeline](../lib/src/editor/timeline_position.dart) can step by one frame in either direction, while the [export grid](../lib/src/media/frame_grid.dart) locates the first frame at or after a layer boundary.

The optional `--clock` check decodes the timestamps of two three-second sources with FFprobe. It compares every timestamp with the production export grid and the lab sampler, then steps between adjacent timestamps in both directions with the editor's frame-step function. All 180 frames at 60000/1001 fps and 90 frames at 30000/1001 fps passed. This test runs in the Dart VM and measures timestamp accuracy. It does not start playback, render a texture or measure audio synchronization.

Use the [Windows preview benchmark](../tool/preview_benchmark.dart) for live presentation measurements. To check alignment under load, record a numbered video with an overlay that alternates every frame. Capture the Windows surface at 1× and 0.5× with audio enabled.

### Earlier player measurements

The previous player converted floating-point seconds to microseconds by truncation. A headless probe measured position events at 1× with a monotonic wall clock and no audio or video surface. The table covers the middle 2.5 s of each three-second synthetic file. These numbers apply only to that earlier implementation. The old process also crashed during delayed native cleanup, so those measurements excluded teardown. The probe did not establish an application crash.

| Source fps | Events | Gap p50 / p95 / max in ms | Previous-frame selections using strict floor | With 1 µs tolerance |
| --- | ---: | --- | ---: | ---: |
| 60000/1001 | 150 | 16.551 / 17.639 / 18.474 | 50 | 0 |
| 30000/1001 | 75 | 33.386 / 34.541 / 34.694 | 25 | 0 |

For example, the second 60000/1001 tick is 33,366.666… µs. Truncation produced 33,366 µs, one microsecond short of the rounded timestamp. The lab keeps this case in [check.dart](../tools/studio_lab/timeline/check.dart) for regression coverage. The sampler uses strict boundaries for decoded timestamps and exact seeks.

## Sampling cost

The [benchmark](../tools/studio_lab/timeline/measure.dart) visits 3,596 ticks of a one-minute 60000/1001 project with a coprime stride of 107. Each strategy warms up for five batches and then alternates order over 11 measured batches. Each row reports the median of the batch averages in **microseconds per seek**. Output counts and transform checksums must match. Timing includes sampling, allocating draw records and reading their fields. It excludes index construction, layout, decoding, rasterization and presentation.

| Layers | Visible span each | Full scan µs | 500 ms bins µs | Draws per batch |
| ---: | ---: | ---: | ---: | ---: |
| 8 | 2 s | 0.081 | 0.061 | 959 |
| 64 | 2 s | 0.199 | 0.071 | 7,672 |
| 512 | 2 s | 1.641 | 0.402 | 61,374 |
| 64 | 60 s | 2.420 | 2.578 | 230,144 |

These small timings vary with JIT warmup and CPU scheduling. A time index helps sparse scenes but duplicates references for long layers and must be rebuilt after timing edits. Keep the linear sampler until a profile of real projects shows a need for the index.
