# Fun presets in a single clip

December 15, 2026 · Windows x64

**Start with effects that preserve clip length.** A camera punch, an impact and temporary attenuation of the game audio already work together. Let the user adjust each part or remove it. Treat an inserted freeze as a separate milestone because it changes the relationship between playback, text, stickers, the selected source and the file budget.

## Try the prototypes

Run these commands at the repository root. The first needs only Dart. The render requires a full system `ffmpeg` and `ffprobe` on PATH. It also exercises the compact build when `build/windows/x64/runner/Release/ffmpeg/bin/ffmpeg.exe` exists.

```powershell
dart tools/studio_lab/fun/fun_lab.dart --check
dart tools/studio_lab/fun/fun_lab.dart 6
```

[The harness](../tools/studio_lab/fun/fun_lab.dart) generates an original [neon skyline, comet, soundtrack and percussion hit](../tools/studio_lab/fun/scene.dart). It writes under `build/studio_lab/fun/` and replaces earlier lab outputs of the same names. Compare `baseline-fullPcm.mp4`, `punch-fullGraph.mp4` and `hang-fullGraph.mp4`. Files ending in `compactPcm.mp4` use the app's FFmpeg. Rendered files are test artifacts in lossless HEVC with AAC. For a new run, read `results.json` in that build directory.

The [two editable cues](../tools/studio_lab/fun/preset.dart) share a marker at frame 42, or 1.400 seconds. Change their camera, sound or hold fields in Dart to experiment. The harness validates the supplied fixtures, including their expected marker and audibility.

| Part | Punch | Hang time |
| --- | --- | --- |
| Camera | Rise to 1.50× in 3 frames, return in 12 | Rise to 1.35× in 4 frames, hold, return in 9 |
| Impact | Full gain | 80% gain |
| Game audio | Duck to 25% over 40 ms, sustain for 250 ms, recover over 125 ms | Same envelope plus 500 ms of inserted silence in the game audio |
| Source time | Unchanged | Repeat the marker frame 15 additional times |
| Output | 90 frames, 3 seconds | 105 frames, 3.5 seconds |

## What the measurements show

The [raw observations](../tools/studio_lab/fun/results.json) contain six timed runs per cell after one warm-up. Each round rotates route order within a cue. The timer covers process launch, input reads, filters, encoding, MP4 writes and, where applicable, the Dart mix and WAV write. Fixture generation and verification are outside the timer. The input is raw 360 × 640 YUV420p at 30 fps with 48 kHz mono PCM. Both builds use one filter thread, x265 ultrafast lossless with two frame threads and no worker pool, and 128 kb/s AAC. The host has an Intel Core i7-13700K and Dart 3.13.1.

| Median wall time in ms | Full FFmpeg 7.0.1 with audio graph | Full 7.0.1 with Dart mix | Compact 9.1 with Dart mix |
| --- | ---: | ---: | ---: |
| Baseline, original WAV directly | — | 158.2 | 142.5 |
| Punch | 278.5 | 291.4 | 267.8 |
| Hang time | 257.6 | 272.2 | 261.1 |

The full build took about 13–15 ms less with its native audio graph than with the separate Dart mix. The observed ranges overlap. This small fixture does not establish a decisive speed advantage. The stronger reason to try a native graph is that a real game stream would otherwise need separate PCM decoding. The two FFmpeg builds differ in version and packaging, so the differences between columns two and three cannot be attributed to packaging alone.

On the compact build, Punch added 125.3 ms over the baseline. This includes the higher cost of encoding the changed picture. Hang time repeats a less enlarged frame and uses a different ramp. Its lower median does not isolate the cost of a freeze. These are software export measurements on synthetic raw video. They do not measure compressed input decoding, production rate control, GPU behavior, live Flutter playback, or the cost of 1080p60.

## What survived decoding

- All twelve MP4s, including the two controls and four boundary cases, had two streams starting at zero with durations within 1 ms of the model. The harness checks the last render of each timed case.
- Lossless frame hashes matched the source on all 76 unscaled Punch frames and 78 unscaled Hang time frames for each route. An 8 × 8 luma check at the peak confirmed the white comet core remained centered. All 15 inserted frames matched the marker. These checks do not assert identical interpolation on the ramps.
- With the camera and impact disabled, a two-frame insertion at the first frame produced 92 frames. A one-frame insertion at the very last frame produced 91. Both builds reproduced every expected frame hash, including the tail.
- Each decoded hit peaked 25 samples (0.52 ms) after the marker. This measures the position of the synthetic transient peak. Device latency remains untested. Against the expected PCM mix, signal-to-error ratios after AAC were 31.0–54.1 dB for the two effects. Raw decoding yielded 384 trailing samples for Punch and 960 for Hang time beyond the intended stream duration. The comparison checks the intended interval and rejects a short decode or padding of 1,024 samples or more.
- Model checks cover reverse seeks, out-of-range markers, no audio bed and removing the sound without moving the camera. The no-bed case still needs an end-to-end test against an actual silent video.

Two failures in the first implementation affected the exported picture. The compact build began zooming one frame early when the [scale expression](https://ffmpeg.org/ffmpeg-filters.html#scale) used `n`. A local `print(n-30*t)` probe on zero-based CFR input reported 1 on 9.1 and 0 on 7.0.1. The prototype now uses `round(t*30)`. On the full build, implicit crop offsets left the original center near the bottom right as the scaled frame grew. Computing both [crop offsets](https://ffmpeg.org/ffmpeg-filters.html#crop) from the same envelope restored the center. The scaled dimensions increase in multiples of four so the centered offsets are even. Check preview against the same quantization at small sizes.

## Audio and runtime choice

The full path trims the bed at the marker, inserts silence for the hold, applies a sample envelope and adds the impact with [sample-based delay](https://ffmpeg.org/ffmpeg-filters.html#adelay) and [mixing](https://ffmpeg.org/ffmpeg-filters.html#amix). The bed determines the output length. The controlled fixture leaves ample headroom. Real recordings need a defined peak policy and short fades across hold boundaries to avoid clicks.

The compact path calculates the same PCM in Dart and feeds a WAV alongside the video. Local `-filters`, `-muxers` and `-demuxers` checks on 9.1 confirmed WAV input, dynamic scale, crop, setpts and fps. The current [runtime profile](../windows/ffmpeg/build-runtime.sh) lacks the audio graph above and direct PCM output. This experiment supplied an existing PCM bed. It does not demonstrate extracting one from an arbitrary recording using the packaged binary alone.

For the first release, measure an isolated 9.1 build adding `aeval`, `volume`, `adelay` and `amix` with their dependencies. Normalize the input sample rate before indexing samples. Extend the mono expression to preserve both channels, test a silent input, and verify headroom with overlapping hits. Add `asplit`, `asetpts` and `concat` for inserted holds only when needed. Compare package size, throughput and decoded PCM against a block-based mixer with a real PCM decoder. At 48 kHz, ten minutes of stereo signed 16-bit samples occupy about 110 MiB per buffer. Avoid whole-file materialization for long clips.

## Integration contract

1. **Insert one group.** Store the marker, recipe version, child IDs and independent settings for camera, sound, attenuation and optional text or sticker cues. One undo removes the group. Removing a child preserves sibling timing. Validate numeric ranges before compiling commands. Keep arbitrary FFmpeg expressions out of project files.
2. **Resolve time once.** Use half-open intervals on the output clock. With a hold of H frames at A, output frames before A use their own index. From A onward the source index is `max(A, output - H)`. Freeze the bed for H frame periods and resume at A. Effects remain on output time. Later source-anchored overlays move with their source. For fractional rates compute each audio boundary from the absolute rational timestamp and subtract adjacent boundaries. The lab's fixed 1,600 samples per frame applies only at 30 fps and 48 kHz.
3. **Preview from the same mapping.** Apply the camera to the framed source before overlaying text and stickers. On a seek, recompute camera and sound state without replaying a stale hit. For holds, pause source advancement while advancing the output clock. Test pause, resume, repeated seeks and hold removal with audio enabled. Record displayed frames and loopback audio before claiming parity.
4. **Plan the exported timeline.** Keep the original source trim separate. [VideoEngine](../lib/src/media/video_engine.dart) uses the selected interval for duration, progress and size retries, and currently maps audio only when the input has it. Use the final composition duration and the presence of any audible output for [profile planning](../lib/src/export/encoding_plan.dart), TikTok limits, both x265 passes, retry budgets and progress. Handle a silent recording with an audible hit. Preserve the existing export path when no edits are present.
5. **Normalize before applying the lab graph.** Preserve keyframe pre-roll handling, trim, rotation, sample aspect ratio and profile crop. Establish zero-based CFR timestamps with a time base of one output frame before shifting PTS. The hold uses [setpts](https://ffmpeg.org/ffmpeg-filters.html#setpts_002c-asetpts) to move later frames and [fps](https://ffmpeg.org/ffmpeg-filters.html#fps) to fill the gap. Test 29.97, 59.94, a 60-to-30 conversion, jittery sources, long clips, cancellation and a size retry. Block an inserted hold that would exceed a profile limit. Leave overlapping time-changing effects out of the first implementation.
