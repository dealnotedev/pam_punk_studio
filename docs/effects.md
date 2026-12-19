# Video effects in Pam Punk Studio

Choose **Edit video**, then **+ → Effects** above the filmstrip. Hover over a tile to see its motion on a miniature scene, then click at the desired playhead position. **Preview effect** plays the selected interval on the recording. **Turn off (keep settings)** keeps the timing and settings while excluding that layer from playback, copied frames and exported video.

| Tab | Available effects |
| --- | --- |
| Camera | Punch Zoom, Smooth Zoom, Shake, Impact |
| Glitch | RGB Split, Digital Glitch, VHS, Pixelate |
| Light | White Flash, Black Flash, Neon Glow, Black & White, Negative, Dramatic Red |
| Fun | Fisheye, Spin, Screen Flip, Comic Book, Earthquake |

Drag a strip or either edge for rough timing. Use the start and end fields or the focused handle's arrow keys for precision. The duration buttons set the interval to 0.25, 0.5, 1 or 2 seconds when the recording has room. Each effect has its own row, even when effects overlap. Click the pencil on a row to adjust its strength or reset its settings. Use the buttons above the filmstrip to duplicate or delete the selected effect. The copy starts where the original ends, or ends where it starts when there is no room after it. A copy never goes on top of the same effect, such as the original or an earlier copy, where it would make the effect twice as strong. When neither side has room in the video, Duplicate is unavailable. Punch Zoom, Smooth Zoom, Impact and Fisheye also have horizontal and vertical focus controls. White Flash and Black Flash fade once per interval.

Effects change the picture without moving the audio or changing the clip length. Text and stickers stay readable over camera motion and color adjustments. Effects share the layer list and undo history with text and stickers. The editor [saves all layers](../README.md#save-and-reopen-an-edit) together with the trim and crop in the local SQLite catalog.

The compositor expects SDR artwork. Export stops before rendering visible text, stickers or effects on PQ, HLG and unsupported wide-gamut footage. The project remains editable. Use a BT.709 SDR source for these compositions. Bit depth alone does not trigger the check. Plain export remains available without automatic tone mapping.

## How preview and export stay aligned

1. The [timeline](../lib/src/editor/text/caption_timeline.dart) stores intervals in the original recording's clock. The start is inclusive and the end exclusive. [FrameGrid](../lib/src/media/frame_grid.dart) maps the trimmed output back to this clock with a single rounding step per frame. A trim through a zoom preserves its progress.
2. [EffectFrame](../lib/src/editor/effects/effect_frame.dart) evaluates all active layers into 24 floating-point values. Zoom centers are weighted by the amount of zoom, rotations and shake offsets accumulate, and color amounts saturate. The strongest fisheye amount uses the last active fisheye's center. The effect categories follow a fixed processing order. Overlapping layers of the same effect can strengthen it up to its limit.
3. The [Windows shader](../shaders/studio_effects.frag) reads the clipped video texture before the foreground and controls. It combines sampling, mirrored borders, color separation, edge detection, tint and fades in one pass. The same program draws hover tiles and [copied frames](../lib/src/editor/text/caption_export.dart). Live filtering requires a renderer with shader image filter support. The editor warns when it is unavailable.
4. [VideoEffects](../lib/src/media/video_effects.dart) writes one 16-byte header and 100 bytes per active frame in the private export directory. A one-minute effect at 60 fps uses 360,016 bytes, independent of output resolution and layer count. The [bundled FFmpeg filter](../windows/ffmpeg/vf_pamfx.c) maps this file, looks up parameters by timestamp and processes slices of RGB0 frames on CPU. Cropping and scaling precede the effect. PNG and animated overlays follow it. All retries and both encoding passes reuse the same track.
5. A job with no active effects uses the original export path. An active effect requires CPU-accessible video frames and RGB conversion, including on the unaffected parts of that job. Hardware decode and encoding remain available. Differences in video color conversion, viewport resolution, sampling, chroma subsampling and final compression can change pixels slightly.

## Windows playback measurements

On December 15, 2026 the Windows release harness ran on an Intel Core i7-13700K and GeForce RTX 4080 with driver 621.14. All eight cases used the editor's [SourcePlayer](../lib/src/editor/source_player.dart) with D3D11VA decoding and Flutter Impeller OpenGL ES. The silent H.264 test pattern was 1920 × 1080 at 60 fps. Both viewports used the same full-size texture. Each case ran once for three seconds after 800 ms of warm-up.

| Viewport | Effect | Flutter frames | Position updates | Raster median | Raster p95 | Build p95 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 720p | None | 432 | 180 | 0.484 ms | 0.622 ms | 0.070 ms |
| 720p | Black & White | 433 | 181 | 0.690 ms | 0.950 ms | 0.087 ms |
| 720p | Smooth Zoom | 432 | 180 | 0.551 ms | 0.723 ms | 0.076 ms |
| 720p | Four combined | 432 | 180 | 0.518 ms | 0.752 ms | 0.102 ms |
| 1080p | None | 432 | 180 | 0.355 ms | 0.440 ms | 0.040 ms |
| 1080p | Black & White | 432 | 180 | 0.565 ms | 0.769 ms | 0.076 ms |
| 1080p | Smooth Zoom | 432 | 180 | 0.496 ms | 0.697 ms | 0.074 ms |
| 1080p | Four combined | 432 | 180 | 1.028 ms | 1.296 ms | 0.135 ms |

The combined case used Smooth Zoom, Shake, RGB Split and Neon Glow at their default intensities. The player advanced by about three seconds in every case. Flutter drew about 144 frames per second while the playhead advanced about 60 times per second. Multiple Flutter frames can show the same source image. No measured Flutter raster duration exceeded 16.67 ms.

These timings describe Flutter's work on an offscreen window. They exclude display scanout and do not measure GPU execution directly, dropped decoder frames, audio synchronization, gallery activity or the rest of the editor. Small differences can reflect scheduling and clock variation. Test on slower graphics hardware before setting a minimum specification.

[Export measurements](effects-export-benchmark.md) cover wall time, hardware encoding, x265 and the difference between a brief pulse and a continuous combination.

## Picture and timing checks

The new harness generated 19 distinct 640 × 360 shader PNGs. Each matched the SHA-256 digest of its earlier reference on the same synthetic input. In the original lossless export comparison, the reference frames and their exports differed by **0.358 sample levels out of 255** on average. The highest per-effect mean absolute error was 0.708 for Comic Book. Negative and Screen Flip matched exactly in this test. Each effect was sampled once on a high-contrast test pattern. These numbers do not describe the additional losses of a delivery encode.

The editor also exported a six-second 360 × 640 clip with eight timed effects, a comic caption, an animated sticker and mono sound. Independent decoding verified all 180 video frames and a six-second AAC track. Separate integration tests verified individual frame boundaries on a two-pass landscape encode and a 29.97 fps vertical crop with overlapping text and an animated GIF.

## Reproduce locally

Run from the repository root on Windows x64 with the project Flutter SDK and a full FFmpeg on PATH for the synthetic inputs and independent decoding. The application and the comparison use the bundled runtime for encoding.

```powershell
flutter build windows --release
.\tools\studio_lab\build_lab.ps1 -Effects
$lab = (Resolve-Path build/studio_lab/effects).Path
ffmpeg -v error -y -f lavfi -i "testsrc2=size=1920x1080:rate=60" -frames:v 360 -c:v libx264 -preset ultrafast -crf 17 "$lab/source.mp4"
ffmpeg -v error -y -f lavfi -i "testsrc2=s=640x360:d=1:r=30" -frames:v 1 "$lab/sample.png"
$run = Start-Process -FilePath "$lab/EffectsLab.exe" -WorkingDirectory $lab -WindowStyle Hidden -Wait -PassThru
if ($run.ExitCode -ne 0) { throw (Get-Content "$lab/preview-error.log" -Raw) }
Get-Content "$lab/preview.json"
flutter test tools/studio_lab/effects_compare_test.dart --dart-define=PAM_COMPARE_EFFECTS=true
Get-Content "$lab/comparison.csv"
flutter test --dart-define=PAM_TEST_CAPTION_EXPORT=true --dart-define=PAM_TEST_EFFECT_EXPORT=true
```

The [preview harness](../tools/studio_lab/effects_preview.dart) writes one GPU-rendered PNG per effect. The [comparison](../tools/studio_lab/effects_compare_test.dart) sends the same image and parameters to the production filter at 233,333 microseconds into one-second effects with focus at (0.3, 0.4). It encodes lossless HEVC, decodes both paths as 8-bit YUV 4:2:0, and compares the mean absolute difference for every effect. The integration tests separately exercise trim, fractional rates, audio, animated artwork, overlay order, cropping and the two-pass encoder.
