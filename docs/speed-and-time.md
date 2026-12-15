# Speed & Time

[Watch the result](images/time-demo.mp4) · [Open the speed controls](images/editor-time.png) · [Browse the Time presets](images/editor-time-presets.png)

## Edit a section

Pause at the event, open **Speed & Time**, and hover over a tile for a motion preview. Click it to add an interval and play the result. Drag the cyan strip to move the edit, drag either end to resize it, or enter exact times in the inspector. Adjacent edits can touch. An overlapping edit is rejected, including when it belongs to a group. Bypassed edits keep their position reserved.

| Mode | What happens to the selected section |
| --- | --- |
| Slow Motion | Plays at half speed by default. A rate of 0.125× stretches one second to eight. |
| Speed Up | Starts at 2×. At 8×, eight seconds take one second. |
| Speed Ramp | Changes speed linearly over output time. Drag either graph handle, use the shortcuts or swap the endpoints. |
| Freeze Frame | Replaces the interval with its first frame for 50 ms to 10 s. The recording is silent during the hold. |
| Reverse | Plays the frames and original sound in reverse order. |
| Replay | Plays the interval 2–8 times in total. |
| Boomerang | Plays forward, backward, then forward again. Each pass includes both endpoints. |
| Stutter | Repeats a short burst. The default is four plays of 120 ms each. |

**Mute source audio** silences the recording inside the edit. Speed adjustments change its pitch. Added sounds keep their original pitch and length, subject to the final cut. Independent sound cues can fire again on repeated passes. Slow motion repeats available frames. It does not synthesize intermediate movement.

The source timeline keeps its original scale. **Selection** shows the input duration and **Result** shows the duration used for the export budget and posting checks. The small speed control on the video changes monitoring speed only. **Preview edit** plays just that interval. Close **Edited preview** to return to the recording. Space plays the edited selection from the playhead. Seeking into a repeated section selects its first pass.

## Time presets

![The Time library with input and output duration on every card](images/editor-time-presets.png)

**Fun Presets → Time** has 16 editable recipes. **Directed by...** and **To Be Continued** combine a freeze, monochrome effects, titles and original synthesized musical cues. **Wait for it** slows down before the reveal. **Instant Replay** and **What just happened?** repeat the action with timed zooms. The other recipes are Reverse Card, Out and Back, Lag Spike, Speedrun, Slow Clap, Exhibit A, Memory Lane, Buffering, Zero to Hero, Final Boss and Double Take.

Choosing a recipe inserts all members in a single undo step. Move the group, open a member to customize it, or save a selection as a new preset. Group members follow the relative timing of the whole reaction. For example, a zoom scheduled halfway through a two-play replay starts with the second play. Ungrouping makes the layers follow their individual source intervals.

![A reopened project with a ramp followed by a monochrome freeze and titles](images/editor-time-combined.png)

The [demo](images/time-demo.mp4) starts with a six-second 360 × 640 recording at 30 fps. A ramp from 0.25× to 1.4× covers 0.600–2.400 s. **Directed by...** replaces 2.680–5.130 s with a 3.100 s hold. The player and export both yielded 211 frames. The editor wrote HEVC with AAC. The browser copy uses H.264 and the exported audio stream.

## Timing model

- [TimeMap](../lib/src/editor/time/time_map.dart) intersects the edits with the trim, preserves normal gaps and builds ordered passes on a zero-based output clock. Project files keep the source positions. Trimming into a ramp applies both endpoint speeds to the remaining source span. Trimming into a freeze holds the first surviving frame.
- Given initial speed **a**, final speed **b**, and source length **L**, a ramp lasts **2L / (a + b)**. At normalized output time **t**, the source fraction is **t(2a + (b − a)t) / (a + b)**. [TimePass](../lib/src/media/time_plan.dart) inverts this function for seeking. Video and audio boundaries use absolute frame and sample indices.
- [TimeFilters](../lib/src/media/time_filters.dart) samples the video curve and resamples the recording at 48 kHz. A ramp uses up to 64 audio windows, targeting 30 ms each. The mixer applies cues and ducking on the edited clock. Grouped visuals span the recipe. Independent visuals follow each selected pass, merging adjacent pieces across rate changes.
- [TimePreview](../lib/src/editor/time/time_preview.dart) renders one temporary recording at up to 960 pixels on its long edge and up to 60 fps. It reuses the same proxy on replay. Moving a speed control cancels older requests and waits 180 ms after the last adjustment. The second player drives live effects, text, stickers and sound cues. Returning to the source keeps the last proxy available until another render, a clip change or disposal. Full selection playback prepares the whole selected range first. For faster feedback on long clips, use **Preview edit**.
- Export reads the original source directly. Crop and scale precede the timing graph, then source effects and foreground overlays run on the edited clock. Software two-pass encoding, size retries and hardware fallback share the same graph. Projects without active time edits retain their normal path.
- A reverse or repeated interval exceeding 256 MiB of decoded YUV420 frames uses [pamloop](../windows/ffmpeg/vf_pamloop.c). The filter stores one copy per interval in the private job directory. Windows deletes the file on close, including process termination. Allow approximately 1.5 × width × height × source frames in scratch bytes. At 3840 × 2160 and 60 fps, one second needs about 712 MiB of free space.

## Performance on Windows

Measurements on December 15, 2026 used an i7-13700K, RTX 4080 and the bundled FFmpeg 9.1 build. The input was five seconds of synthetic 1920 × 1080 H.264 at 60 fps with 48 kHz stereo AAC. Each effect occupied 1.100–1.900 s. The short test selected 1–2 s. The full boomerang lasted 6.6 s. The ramp ran from 0.5× to 1.5×.

| Case | 960 × 540 NVENC preview | 960 × 540 x265 preview | 1080p60 TikTok NVENC export | Peak export working set |
| --- | ---: | ---: | ---: | ---: |
| One-second selection with reverse | 300 ms | 343 ms | — | — |
| Five seconds without edits | 543 ms | 580 ms | 2.535 s | 482 MiB |
| Reverse | 543 ms | 614 ms | 2.605 s | 828 MiB |
| Boomerang | 557 ms | 688 ms | 3.195 s | 838 MiB |
| Speed Ramp | 580 ms | 569 ms | 2.596 s | 705 MiB |

These are individual uncached measurements from starting the engine to publication and cleanup. They exclude fixture creation, hardware detection (348 ms), player startup, seeking and slider debounce. Both preview encoders used hardware decoding. The unedited preview is a benchmark baseline. The editor normally plays that source directly. The working set covers the FFmpeg process and excludes Flutter and GPU memory. The Discord profile required a size retry on some cases and took 2.55–6.44 s.

A separate filter-only comparison used 48 synthetic 3840 × 2160 frames at 30 fps with null output. In-memory reverse used 586.8 MiB peak and took 304 ms. The disk filter used 131.9 MiB and took 569 ms. The disk strategy trades I/O for lower peak memory on large reverse and repeat regions.

## Validation

The native Windows editor inserted the ramp, changed both speeds, reused the preview, added a freeze preset, exported the file, and reopened all eight layers. A full selection preview then reported 7.033 s. The HEVC stream lasted 7.0333 s and the AAC stream lasted 7.0318 s. The machine had no audio output device. Audio verification used decoded samples, including frequency, reverse order, mute, cue placement and ducking. Hardware speaker latency remains unmeasured.

Run from the repository root with the bundled Windows FFmpeg built and a separate full FFmpeg and FFprobe on PATH for fixture generation and independent decoding.

```powershell
flutter build windows --release --no-pub
flutter test --no-pub --dart-define=PAM_TEST_TIME_EXPORT=true test/time_export_test.dart test/time_map_test.dart
flutter test --no-pub --dart-define=PAM_BENCH_TIME=true --dart-define=PAM_BENCH_TIKTOK=true -r expanded test/time_benchmark_test.dart
```

Omit `PAM_BENCH_TIKTOK` to measure the Discord budget. Set `SOUND_TEST_GENERATOR` to the full FFmpeg executable and `SOUND_TEST_FFMPEG` to the bundled executable when using alternate paths.
