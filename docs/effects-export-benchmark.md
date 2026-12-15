# Effects export throughput

On a two-second 1080p60 clip, **Fast exported in 1.28 seconds with no effects, 1.43 seconds with Smooth Zoom and 2.82 seconds with four continuous effects**. Applying that same stack to just the middle half-second brought Fast back to 1.68 seconds. Quality took 4.47, 6.41, 8.84 and 5.73 seconds respectively.

The [benchmark](../tools/studio_lab/effects_export_test.dart) runs the editor's [TikTok export plan](../lib/src/export/encoding_plan.dart) and [VideoEngine.encode](../lib/src/media/video_engine.dart). It measures how long a user waits for an MP4 after opening a recording and selecting an encoder.

## December 15, 2026 results

Windows x64, Intel Core i7-13700K, GeForce RTX 4080, driver 621.14. The app's FFmpeg 9.1 runtime used CUDA decoding throughout. Fast used HEVC NVENC P7 with full features and a 20 Mb/s VBR target. Only its baseline used CUDA scaling. Quality used x265 4.3 on the CPU at the slow preset and CRF 14. The fixture and verification tools were FFmpeg 7.0.1.

| Encoder | Case | Three runs (s) | Median (s) | Frames/s | Time change | MP4 (MB) |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| NVENC | Baseline | 1.290, 1.282, 1.265 | 1.282 | 93.62 | — | 5.56 |
| NVENC | Light | 1.370, 1.372, 1.365 | 1.370 | 87.62 | +6.9% | 4.60 |
| NVENC | Motion | 1.454, 1.421, 1.427 | 1.427 | 84.09 | +11.3% | 5.94 |
| NVENC | Stack | 2.822, 2.820, 2.810 | 2.820 | 42.56 | +120.0% | 5.79 |
| NVENC | Pulse | 1.679, 1.706, 1.648 | 1.679 | 71.48 | +31.0% | 5.61 |
| x265 | Baseline | 4.407, 4.466, 4.605 | 4.466 | 26.87 | — | 6.22 |
| x265 | Light | 4.027, 4.048, 4.162 | 4.048 | 29.65 | -9.4% | 3.98 |
| x265 | Motion | 6.305, 6.408, 6.439 | 6.408 | 18.73 | +43.5% | 6.35 |
| x265 | Stack | 8.744, 8.838, 9.127 | 8.838 | 13.58 | +97.9% | 7.93 |
| x265 | Pulse | 5.730, 5.695, 5.930 | 5.730 | 20.94 | +28.3% | 6.32 |

All 34 exports, including four warm-ups, passed the output checks with the requested encoder on the first attempt. A Dart snapshot build overlapped the third x265 round. Its times were 0.5–3.5% above their respective medians. All measurements are included, and each x265 median came from one of the first two rounds.

Black & White produced smaller files and finished faster with x265 on this pattern. The clip is short enough that process startup matters. Long recordings, actual camera footage, overlays and other hardware can give different results.

## Workload

Each export uses the same two seconds of moving `testsrc2` footage, encoded once as 1920 × 1080 H.264 at 60 fps with x264 ultrafast and CRF 17. The clip keeps its original framing. There is no audio, text or sticker layer.

| Case | Effect settings | Active output frames |
| --- | --- | ---: |
| Baseline | No effect track | 0 |
| Light | Black & White at 100% | 120 |
| Motion | Smooth Zoom at 55% | 120 |
| Stack | Smooth Zoom at 55%, Shake at 50%, RGB Split at 50% and Neon Glow at 65% | 120 |
| Pulse | Same stack from 0.750 s up to 1.250 s | 30 |

Each encoder gets one baseline warm-up and one stack warm-up. Three measured rounds follow in table order, reverse order and table order starting at Motion. The clock starts just before [EffectFrame.track](../lib/src/editor/effects/effect_frame.dart) and stops when the encode task completes. It includes parameter sampling, file I/O, FFmpeg startup, decoding, filtering, encoding, MP4 publishing and temporary workspace cleanup. Source generation, hardware detection, probing and verification are outside the timer.

The harness records the actual encoder, decoder and CUDA scaling flags. It rejects retries, encoder fallback and unexpected use or omission of the `pamfx` filter. A separate FFprobe decodes each result to verify the frame count, HEVC codec, frame size and cadence. The first measured round also checks that a downscaled RGB frame at one second differs from the matching baseline.

## Where time goes

The [track writer](../lib/src/media/video_effects.dart) emits a 16-byte header and one 100-byte record per active frame. The full stack and a single continuous effect both use 12,016 bytes. The short pulse uses 3,016 bytes. The [native filter](../windows/ffmpeg/vf_pamfx.c) looks up each output frame by timestamp, passes inactive frames through and processes active frames in parallel row slices.

The motion case resamples pixels. The stack also reads shifted red and blue samples and four neighbors for glow. Even a short effect routes the whole clip through CPU color conversion. Shortening the active interval saves sampling work while those conversion costs remain. Changes in picture detail can also change HEVC coding time. The wall-time differences therefore measure the complete export path.

## Reproduce on Windows x64

Run in PowerShell from the project root with the Flutter Windows toolchain, CMake and a full FFmpeg installation with libx264 and FFprobe on PATH. The full installation supplies synthetic input and verifies output. Only the app's bundled runtime encodes the HEVC files.

```powershell
flutter pub get
$runtime = Join-Path $PWD 'build/windows/x64/ffmpeg-runtime'
cmake "-DFFMPEG_CACHE_DIR:PATH=$runtime" -P windows/ffmpeg/prepare-runtime.cmake
flutter test --no-pub --dart-define=PAM_BENCHMARK_EFFECTS=true tools/studio_lab/effects_export_test.dart
```

The default run requires NVENC. Add `--dart-define=PAM_EFFECTS_X265_ONLY=true` for a Quality-only run or `--dart-define=PAM_EFFECTS_720=true` for 1280 × 720. Without the benchmark flag, the test validates the frame windows without starting FFmpeg.

Every run writes a new folder under `build/effects-export-lab/` with the input, MP4s, raw `runs.csv` and aggregate `summary.csv`. Throughput is 120 frames divided by median elapsed seconds. The wall-time change is relative to the same encoder's baseline.
