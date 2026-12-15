# Overlay lab

[Findings](../../docs/studio-research.md) · [Implementation plan](../../docs/studio-implementation-plan.md) · [Video](../../docs/images/studio-demo.mp4) · [Editor](../../docs/images/studio-editor.png)

This is an isolated Windows experiment for one short clip. Run commands from the repository root. All artwork, motion and sound come from the included generators and project fonts. Test outputs go to `build/studio_lab/`. Rerunning the tests replaces the generated files for those cases. The small evidence files in this folder remain unchanged.

## Try the editor

If the research build is present, run `build\studio_lab\windows\OverlayLab.exe`. Keep the files beside the executable. Edit the line of text, move either visible layer, toggle the sticker, switch effects and scrub. Preview is silent. Save to a fresh MP4 to hear the mix. Reset restores the starting composition. The lab has a fixed scene and one sticker. It keeps edits in memory. The GIF and WebP import experiment, project model checks and other benchmarks run separately.

To rebuild, use a working Windows x64 [Studio build](../../README.md#build) and the same Flutter SDK that built it. Tested with Flutter 3.47.1 and Dart 3.13.1. The script reads an existing Release runner, plugins, fonts and compact runtime. It compiles the alternate entry point against the cached SDK and stages a separate folder. It does not copy the user's thumbnail cache. This is a local development build. The SDK's internal compiler flags can vary between versions.

```powershell
.\tools\studio_lab\build_lab.ps1
.\build\studio_lab\windows\OverlayLab.exe
```

To smoke-test release-mode rendering without presenting a window, run the following **instead of** opening the editor. A successful run writes `canvas.mp4`, `time-ms.txt` and the generated inputs in a fresh `verification-*` folder next to the executable. The duration measures rendering and encoding after fixture generation. An exception writes `error.txt` and exits with code 1.

```powershell
$process = Start-Process -FilePath '.\build\studio_lab\windows\OverlayLab.exe' -ArgumentList '--verify-export' -WindowStyle Hidden -Wait -PassThru
$process.ExitCode
```

The [editor](editor.dart) and the [integration test](composite_test.dart) share [Take](take.dart). It draws a snapshot at a particular output frame. For this short synthetic demonstration alone, the editor preloads all 90 small source frames. The export fixture can read YUV directly. A real editor needs bounded video decoding and synchronized audio playback. The compact path writes whole RGBA frames to the encoder. The alternative fixed tile in the test only fits the default artwork positions.

## Reproduce the checks

Use the existing Flutter dependency resolution and the Windows Release runtime at `build/windows/x64/runner/Release/ffmpeg/bin`. The import, comparison and Fun experiments also use full system FFmpeg and FFprobe. The tests used 7.0.1 with libwebp_anim, libx264, libx265, HEVC NVENC, CUDA and CPU filters. The Node script uses built-in modules in Node 22.12.0. No npm installation is required.

```powershell
dart analyze tools/studio_lab
flutter test --no-pub test tools/studio_lab --concurrency=4
dart tools/studio_lab/timeline/check.dart
dart tools/studio_lab/timeline/probe.dart
dart tools/studio_lab/fun/fun_lab.dart --check
node --check tools/studio_lab/export.mjs
```

The recorded suite passed 417 tests. One opt-in [Windows credential store test](../../test/windows_tiktok_session_store_test.dart) was skipped. The optional headless media clock check has a documented native teardown issue. Read the [clock limitations](../../docs/studio-timeline-lab.md#playback-clock) before enabling that separate probe.

## Repeat the benchmarks

Run each benchmark separately on an idle machine. Do not take timing samples from a parallel test suite. The environment and raw samples support comparisons on this host. The experiments use different input sizes, presets and clocks, so compare rows within the same experiment.

```powershell
flutter test --no-pub --dart-define=STUDIO_SAMPLES=60 tools/studio_lab/flutter/render_test.dart
flutter test --no-pub --dart-define=STUDIO_MIXED=true --dart-define=STUDIO_SAMPLES=60 tools/studio_lab/flutter/render_test.dart
flutter test --no-pub --dart-define=STUDIO_ROUNDS=5 tools/studio_lab/composite_test.dart tools/studio_lab/stickers_test.dart --concurrency=1
dart tools/studio_lab/timeline/measure.dart
dart tools/studio_lab/fun/fun_lab.dart 6
node tools/studio_lab/export.mjs
```

For a quick export check, use `node tools/studio_lab/export.mjs --smoke`. Add `--cpu` on a machine without NVIDIA support. CPU-only mode changes the matrix to the 1080p software variants. It still requires the local compact binary for the capability probe. Smoke and CPU-only runs use separate output folders.

| Topic | Code and evidence |
| --- | --- |
| Drawing and fidelity | [Method](flutter/README.md), [initial results](flutter/summary.csv), [mixed strategy](flutter/mixed-summary.csv), [pixel differences](flutter/mixed-quality.csv) |
| Animated import | [Variable-duration test](stickers_test.dart), [decode measurements](results/imports.csv) |
| Timing and geometry | [Model](timeline/scene.dart), [checks](timeline/check.dart), [index benchmark](timeline/measure.dart), [FFmpeg probe](timeline/probe.dart), [analysis](../../docs/studio-timeline-lab.md) |
| Camera and audio | [Recipes](fun/preset.dart), [synthesized fixture](fun/scene.dart), [measurements](fun/results.json), [analysis](../../docs/studio-fun-lab.md) |
| Whole composition | [Timings](results/composite.csv), [decoded frame errors](results/parity.csv) |
| Video throughput | [Environment](results/environment.json), [timings](results/timings.csv), [visibility checks](results/visibility.csv) |

The reference MP4 in the documentation is a viewing copy made with the following command. The numeric comparisons use the two HEVC files directly.

```powershell
ffmpeg -i build/studio_lab/demo/canvas.mp4 -c:v libx264 -crf 16 -preset medium -c:a copy -movflags +faststart build/studio_lab/demo/viewing-copy.mp4
```
