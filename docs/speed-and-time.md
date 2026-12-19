# Speed & Time

[Watch the result](images/time-demo.mp4) · [Open the speed controls](images/editor-time.png) · [Browse the Time presets](images/editor-time-presets.png)

## Edit a section

Choose **Edit video** and pause at the event. Open **+ → Speed & Time** above the filmstrip and hover over a tile for a motion preview. Click to add the edit. Drag the cyan strip to move it. The ruler, filmstrip, playhead and layer bars all follow the edited sequence. The dimmed margins show the unused parts of the recording. The inspector lets you select exact source boundaries for edits that consume footage.

Adjacent time edits can touch. For example, place the playhead at the right edge of **Pause** and choose **Slow Motion** to slow down the action from the first resumed frame. If there is less footage available than the default length, the edit stops at the next time edit or the end of the cut.

**Result start** and **Result end** match the ruler. Use the copy buttons to keep the full timestamp, including fractional milliseconds. **Source start** and **Source end** select the original footage to process. To close a gap before a pause, choose **Align to previous end** or paste the previous edit's **Result end** into **Pause at (result)**. When the pause already touches both neighbors, the inspector confirms the alignment and keeps **Hold** editable.

An overlapping time edit is rejected, including when it belongs to a group. The warning gives the occupied interval on the edited timeline. Bypassed time edits keep their position reserved. Text, stickers, effects and sounds can overlap any time edit.

| Mode | What happens to the selected section |
| --- | --- |
| Slow Motion | Plays at half speed by default. A rate of 0.125× stretches one second to eight. |
| Speed Up | Starts at 2×. At 8×, eight seconds take one second. |
| Speed Ramp | Changes speed linearly over output time. Drag either graph handle, use the shortcuts or swap the endpoints. |
| Freeze Frame | Replaces the interval with its first frame for 50 ms to 10 s. The recording is silent during the hold. |
| Pause | Inserts a still frame for 50 ms to 10 s. Video and original audio resume at the point of insertion. |
| Reverse | Plays the frames and original sound in reverse order. |
| Replay | Plays the interval 2–8 times in total. |
| Boomerang | Plays forward, backward, then forward again. Each pass includes both endpoints. |
| Stutter | Repeats a short burst. The default is four plays of 120 ms each. |

## Add a layer during a pause

1. Move to 5.000 s and add **Pause**. Drag the right edge of the cyan strip to 7.000 s or set **Hold** to two seconds. The striped filmstrip shows the added time. Drag the center to move the pause.
2. Click at 5.500 s and choose **+ → Text**. The caption starts half a second into the pause. Its initial end stays inside the hold. Drag its right edge to 6.500 s to hide it before playback resumes, or extend it into the following action.
3. Add a sound or a visual effect at any other point in the hold. Sounds keep playing across the end of a pause or freeze, up to the end of the cut. Press **Space** to play from the cursor. At 7.000 s the recording continues from the original 5.000 s frame.

The same controls work inside a particular replay or backward pass. **Preview edit** plays the selected section. Pausing and selecting a visible caption or sticker keeps the current position in the result. The speed control on the video only changes monitoring speed.

**Mute source audio** silences the recording inside the edit. Speed adjustments change its pitch. Added sounds keep their original pitch and play for their selected length, subject to the final cut. Slow motion repeats available frames.

## Time presets

![The Time library with input and output duration on every card](images/editor-time-presets.png)

**+ → Fun Presets → Time** has 16 editable recipes. **Directed by...** and **To Be Continued** combine a freeze, monochrome effects, titles and original synthesized musical cues. **Wait for it** slows down before the reveal. **Instant Replay** and **What just happened?** repeat the action with timed zooms. The other recipes are Reverse Card, Out and Back, Lag Spike, Speedrun, Slow Clap, Exhibit A, Memory Lane, Buffering, Zero to Hero, Final Boss and Double Take.

Choosing a recipe inserts all members in a single undo step. Move the group, open a member to customize it, or save a selection as a new preset. Group members follow the relative timing of the whole reaction. For example, a zoom scheduled halfway through a two-play replay starts with the second play. Ungrouping makes the layers follow their individual source intervals.

![A reopened project with a ramp followed by a monochrome freeze and titles](images/editor-time-combined.png)

The [demo](images/time-demo.mp4) starts with a six-second 360 × 640 recording at 30 fps. A ramp from 0.25× to 1.4× covers 0.600–2.400 s. **Directed by...** replaces 2.680–5.130 s with a 3.100 s hold. The player and export both yielded 211 frames. The editor wrote HEVC with AAC. The browser copy uses H.264 and the exported audio stream.

## Timing model

- [TimeMap](../lib/src/editor/time/time_map.dart) intersects time edits with the source trim and builds ordered passes on a zero-based output clock. The editor adds the leading trim margin to display those positions. A pause consumes no source time. Trimming into a ramp applies both endpoint speeds to the remaining source span. Trimming into a freeze holds the first surviving frame.
- Layers already attached to footage follow it through changes in speed and repeated passes. Layers added on the edited timeline use independent result timestamps in microseconds. Editing the timing of a single occurrence separates it from the other passes. [Output ripple](../lib/src/editor/text/output_ripple.dart) moves later layers when the duration of a time edit changes.
- Given initial speed **a**, final speed **b**, and source length **L**, a ramp lasts **2L / (a + b)**. At normalized output time **t**, the source fraction is **t(2a + (b − a)t) / (a + b)**. [TimePass](../lib/src/media/time_plan.dart) inverts this function for seeking. Video and audio boundaries use absolute frame and sample indices.
- [TimeFilters](../lib/src/media/time_filters.dart) samples up to 240 source frames per second before applying the output rate. At half speed, one second of 120 fps footage supplies 120 distinct frames for a two-second 60 fps export. At 30 fps, three 817 ms passes receive 25, 24 and 25 frames in both memory and disk modes.
- Audio uses independent 48 kHz boundaries. A ramp uses up to 64 audio windows, targeting 30 ms each. The mixer applies cues and ducking on the edited clock. Source-timed visuals merge adjacent pieces across rate changes.
- A visible layer falling between output samples gets the nearest frame inside the trim. The export dialog lists affected spans in output time and flags consecutive layers that would appear together. Fully trimmed or disabled layers stay out of the export.
- [TimePreview](../lib/src/editor/time/time_preview.dart) uses [PlaybackClock](../lib/src/editor/time/playback_clock.dart) to choose a source frame for each output frame. The same clock drives foreground layers, effects, sounds and the timeline. A rate change keeps the current source position. A repeat count change keeps the current pass when it still exists.
- [SourcePlayer](../lib/src/editor/source_player.dart) shares one [FrameDecoder](../lib/src/editor/time/frame_decoder.dart) across playback of the recording and time edits. The decoder runs [FFmpeg](../windows/ffmpeg/pam_preview.c) on a separate isolate. Reverse playback decodes short windows in forward order and displays them backwards. [Preview quality](preview-quality.md) controls playback resolution. Available graphics memory determines the cache size, up to 180 images. The clock addresses up to 240 source frames per second and skips intermediate requests when decoding falls behind.
- [LivePcm](../lib/src/editor/time/live_pcm.dart) reads up to six eight-second pages of 48 kHz stereo audio through an FFmpeg pipe. [LiveAudio](../lib/src/editor/time/live_audio.dart) samples the recording on the edited clock, applies ducking and mixes in the scheduled cues. A missing audio device leaves video playback available. Neither video nor audio needs a temporary preview file.
- Export reads the original source directly. Crop and scale precede the timing graph, then source effects and foreground overlays run on the edited clock. Software two-pass encoding, size retries and hardware fallback share the same graph. Projects without active time edits retain their normal path.
- A reverse or repeated interval exceeding 256 MiB of decoded YUV420 frames uses [pamloop](../windows/ffmpeg/vf_pamloop.c). The filter stores one copy per interval in the private job directory. Windows deletes the file on close, including process termination. Allow approximately 1.5 × width × height × source frames in scratch bytes. At 3840 × 2160 and 60 fps, one second needs about 712 MiB of free space.

## Hardware preview on Windows

All modes, including time edits in Fun Presets, share the same video path. The [Windows runner](../windows/runner/preview_textures.cpp) identifies Flutter's graphics adapter. The [decoder](../windows/ffmpeg/pam_preview.c) opens a D3D11VA device on that adapter and requests hardware frames from FFmpeg. During a seek it can skip non-reference H.264 and HEVC pictures that occur before the requested interval. Reverse starts with a short window of preceding frames and fills earlier windows during playback.

The [D3D11 video processor](../windows/ffmpeg/pam_surface.h) crops out padding, scales, rotates and converts NV12 or P010 frames to preview-sized BGRA textures. The worker keeps these textures in its bounded cache and copies each requested image to one persistent shared DXGI texture on the GPU. Flutter displays it under the existing effect and foreground layers. Ordinary playback sends no pixel buffers through Dart. **Copy frame** reads a preview-sized image back when requested. The cache limit covers image data. Decoder surfaces, driver allocations and the shared display texture use additional memory.

The hardware path supports SDR with BT.601 or BT.709 color matrices, subject to the driver's codec and video processor capabilities. Missing adapters, unsupported profiles, PQ or HLG transfers, unsupported matrices, decoder errors and texture registration or presentation failures select software playback for the clip. The worker retries the requested position and releases the abandoned cache. Audio mixing stays on the CPU. The **Fast** and **Quality** export settings remain independent of preview acceleration.

## Performance on Windows

The December 15, 2026 runs used an i7-13700K, RTX 4080 and bundled FFmpeg 9.1 on Windows.

### Live preview at 540p

The original comparison below used the size now called **Performance**. See [preview quality measurements](preview-quality.md#windows-measurements) for tests through 4K.

We compared the software player in `bbc6029` with D3D11VA in the Windows release runner. Each build opened the same nine-second H.264 sources at 60 fps, with three independent processes per build and resolution. The inputs used 8-bit 4:2:0 BT.709, a keyframe every second, B-frames and stereo AAC. Each process opened a fresh decoder, then played all eight default edits in the same order at different positions. The preview was 960 × 540 for both inputs. Audio monitoring was muted. The test includes the player and Flutter rendering, with no gallery or foreground effects.

Values read **previous software player → hardware player**. Each entry is the median of three runs. First-frame timing ends at the end of the Flutter frame containing the first image. The cold column includes opening the decoder and registering the texture. Switching is the median across the eight edits after opening. The full editor starts reading nearby frames as soon as the panel opens, which can hide some of the cold cost.

| Input | Cold first frame (ms) | Switching (ms) | CPU seconds per second | CPU reduction | Sampled working set (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1080p60 | 43.6 → 63.5 | 30.6 → 10.6 | 0.464 → 0.128 | 72.4% | 369 → 222 |
| 4K60 | 52.5 → 84.6 | 76.8 → 19.3 | 1.075 → 0.208 | 80.6% | 533 → 385 |

CPU time covers the runner process, including the decoder and Flutter threads, from the first image to the end of each playback window. A value of 1.0 corresponds to one logical core fully occupied. The aggregate weights each mode by elapsed playback time, excluding the cold run. Memory is the largest process working set sampled at the ends of the windows. It excludes dedicated video memory, where the accelerated player now stores its frame cache.

| Input | Mode | First Flutter frame (ms) | New images/s | Longest gap (ms) | CPU seconds per second |
| --- | --- | ---: | ---: | ---: | ---: |
| 1080p60 | Speed Up | 23.9 → 10.0 | 59.7 → 59.7 | 23.3 → 22.1 | 0.55 → 0.13 |
| 1080p60 | Slow Motion | 41.1 → 23.9 | 29.3 → 29.3 | 41.5 → 36.3 | 0.21 → 0.09 |
| 1080p60 | Reverse | 68.0 → 9.7 | 59.7 → 59.7 | 23.1 → 28.9 | 0.63 → 0.12 |
| 1080p60 | Speed Ramp | 29.2 → 10.1 | 54.2 → 54.5 | 41.3 → 38.5 | 0.40 → 0.16 |
| 1080p60 | Replay | 24.6 → 10.0 | 59.5 → 60.0 | 22.6 → 22.3 | 0.36 → 0.09 |
| 1080p60 | Boomerang | 29.0 → 9.0 | 58.4 → 58.8 | 50.5 → 42.8 | 0.56 → 0.14 |
| 1080p60 | Stutter | 34.5 → 12.6 | 54.6 → 54.6 | 34.7 → 35.0 | 0.22 → 0.11 |
| 1080p60 | Freeze Frame | 20.1 → 9.5 | 0.0 → 0.0 | — | 0.02 → 0.13 |
| 4K60 | Speed Up | 64.6 → 19.1 | 59.7 → 59.7 | 23.1 → 22.6 | 1.42 → 0.15 |
| 4K60 | Slow Motion | 125.2 → 97.1 | 29.3 → 29.3 | 38.5 → 36.1 | 0.51 → 0.10 |
| 4K60 | Reverse | 195.5 → 22.5 | 59.7 → 59.7 | 29.5 → 34.7 | 1.71 → 0.46 |
| 4K60 | Speed Ramp | 81.1 → 24.5 | 53.8 → 54.2 | 58.6 → 37.0 | 0.92 → 0.14 |
| 4K60 | Replay | 65.6 → 15.0 | 59.5 → 59.6 | 23.7 → 22.4 | 0.59 → 0.10 |
| 4K60 | Boomerang | 70.9 → 12.1 | 58.8 → 59.2 | 35.0 → 46.7 | 0.96 → 0.24 |
| 4K60 | Stutter | 107.0 → 50.0 | 56.9 → 54.7 | 34.4 → 33.5 | 0.37 → 0.11 |
| 4K60 | Freeze Frame | 6.1 → 9.7 | 0.0 → 0.0 | — | 0.09 → 0.06 |

Speed Up at 2× and Reverse each ran for 3.5 seconds. At half speed the player holds each source image for two output frames. Freeze Frame sends one image and holds it, so there are no subsequent image updates. The 420 ms Stutter window is particularly sensitive to one frame landing outside the sample. A texture update counts a new image sent to Flutter. These timings do not measure physical display latency.

The CPU savings were largest during continuous 4K playback. Opening a fresh GPU device took longer at both resolutions. Some maximum gaps also increased, including 4K Boomerang. The figures describe this machine and these clips. File structure, drivers and memory pressure affect seeks and playback.

The [benchmark target](../tool/preview_benchmark.dart) includes the exact fixture generation and launch commands. Set `PAM_PREVIEW_CPU=1` to exercise the current software fallback. The recorded baseline used the original player from `bbc6029` with the same cases and a listener on its image notifier. The GPU runs verified that every new image used a texture. Separate captures of the Flutter output and **Copy frame** on the same hold differed by a mean of 1.03 and 1.16 RGB levels out of 255 for the two resolutions after matching the window dimensions.

### Export

With a five-second synthetic H.264 input at 1080p60, the TikTok NVENC export took 2.578 s without edits, 2.618 s for Reverse, 3.301 s for Boomerang and 2.701 s for Speed Ramp. Each effect occupied 1.100–1.900 s. Boomerang produced 6.6 s of output. The ramp ran from 0.5× to 1.5×. Each measurement covers a single export, excluding fixture creation and hardware detection.

A separate filter-only comparison used 48 synthetic 3840 × 2160 frames at 30 fps with null output. In-memory reverse used 586.8 MiB peak and took 304 ms. The disk filter used 131.9 MiB and took 569 ms. The disk strategy trades I/O for lower peak memory on large reverse and repeat regions.

## Validation

The Windows editor played all eight modes, kept playing through 18 successive ramp changes, inserted **Directed by...** and exported the result. Decoder tests use numbered frames to check reverse order, seeking across a variable-rate gap, delayed B-frames and display rotation. The machine had no audio output device. Audio verification used decoded samples, including frequency, reverse order, mute, cue placement and ducking. Hardware speaker latency remains unmeasured.

Run from the repository root with the bundled Windows FFmpeg built and a separate full FFmpeg and FFprobe on PATH for fixture generation and independent decoding.

```powershell
flutter build windows --release --no-pub
flutter test --no-pub --dart-define=PAM_TEST_TIME_EXPORT=true test/source_player_test.dart test/frame_decoder_test.dart test/live_audio_test.dart test/playback_clock_test.dart test/time_export_test.dart test/time_map_test.dart
flutter test --no-pub --dart-define=PAM_BENCH_TIME=true --dart-define=PAM_BENCH_TIKTOK=true -r expanded test/time_benchmark_test.dart
```

For the opt-in hardware suite, add `--dart-define=PAM_TEST_GPU_PREVIEW=true` alongside `PAM_TEST_TIME_EXPORT`. These tests require a D3D11 adapter with H.264, HEVC Main 10 and AV1 support. Fixture generation uses libx264, libx265 and libaom-av1. The tests verify device frames, rotation, seeks, cache eviction and software recovery. Run `flutter test --no-pub test/preview_texture_test.dart` for the adapter-independent texture lifecycle tests.

Omit `PAM_BENCH_TIKTOK` to measure the Discord budget. Set `SOUND_TEST_GENERATOR` to the full FFmpeg executable and `SOUND_TEST_FFMPEG` to the bundled executable when using alternate paths.
