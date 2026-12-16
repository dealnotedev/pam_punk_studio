# Preview quality

Open **Preview quality** beside the speed control. The menu changes the video texture during ordinary playback and all eight Speed & Time edits. A fixed setting lists the maximum number of pixels on the long edge. The button shows the resulting playback dimensions for the recording. For example, **High** limits a 3440 × 1440 recording to 1920 × 804. The choice leaves the edit, audio, timeline position and export resolution unchanged. If saving the preference fails, the player keeps the choice for this session and offers **Retry**.

| Setting | Landscape 16:9 playback | Portrait 9:16 playback |
| --- | --- | --- |
| Auto (default) | Follows the player | Follows the player |
| Performance | 960 × 540 | 540 × 960 |
| Balanced | 1280 × 720 | 720 × 1280 |
| High | 1920 × 1080 | 1080 × 1920 |
| Ultra | 2560 × 1440 | 1440 × 2560 |
| Original | Source size | Source size |

These are upper limits. For other aspect ratios the long edge determines the scale. Small sources keep their native dimensions. Pause to inspect a source-resolution frame. A choice made while paused takes effect on resume. The player still fits the image into the available space. Export reads the original recording and uses the output settings.

## Automatic playback

[PreviewMonitor](../lib/src/editor/preview_monitor.dart) accounts for display scaling, the visible crop and the graphics adapter's remaining local memory budget. [PreviewResolution](../lib/src/editor/preview_resolution.dart) picks the smallest step that covers the physical player area within those limits. Auto shows the target short edge in the menu. On a wide player it also appears on the button.

The [player](../lib/src/editor/source_player.dart) uses the same decoder, frame cache and output clock for the recording and its time edits. About once a second it checks missed output deadlines and requests still decoding at the next deadline. Two consecutive overloaded samples lower Auto by one step. Six consecutive stable samples restore one step up to the current ceiling. Fixed choices ignore this feedback.

The Windows runner queries the Flutter adapter's DXGI budget when a clip opens and during playback. The editor sizes its cache using the budget left after current usage.

| Available memory | Under 1 GiB | 1–2 GiB | 2–4 GiB | 4–8 GiB | 8 GiB or more | Unknown |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| GPU cache target | 64 MiB | 128 MiB | 256 MiB | 512 MiB | 1024 MiB | 192 MiB |

Each cached BGRA frame costs four bytes per pixel. The worker allocates slots on demand, up to 180. Software playback targets at most 192 MiB. A minimum of two slots preserves the preceding image across variable frame rate gaps. At very high resolutions these two images alone can exceed the target. Decoder surfaces, the shared display image and driver allocations use additional memory.

The [native decoder](../windows/ffmpeg/pam_preview.c) can replace the scaling surfaces without reopening the recording. The previous shared texture stays registered until Flutter can display its replacement. The frame grid supports input rates up to 240 fps. The display refresh rate and decoding speed determine how many frames reach the screen. Preview dimensions are limited to 16,384 pixels per side and 64 × 1,024² pixels in total.

The gallery uses a 960-pixel long edge and a 32 MiB cache. The export window uses 1280 pixels and 64 MiB. Both retain their playback resolution when paused. The editor restores the source resolution on pause for inspection and **Copy frame**, including on the software path.

## Windows measurements

On December 15, 2026, the [preview benchmark](../tool/preview_benchmark.dart) ran on an i7-13700K and RTX 4080. The inputs were nine-second H.264 recordings at 60 fps with B-frames and a one-second keyframe interval. Each source and distinct playback resolution ran in a fresh release process. All 64 measured edits used D3D11VA. For the 1080p source, High, Ultra and Original resolve to the same dimensions.

| Source | Texture | Cache slots | First frame (ms) | Speed Up (/s) | Reverse (/s) | Boomerang (/s) | CPU (s/s) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1080p | 540p | 180 | 9.5 | 59.7 | 60.0 | 58.8 | 0.14 |
| 1080p | 720p | 180 | 8.5 | 59.7 | 59.7 | 58.8 | 0.11 |
| 1080p | 1080p | 129 | 7.0 | 59.7 | 59.7 | 58.8 | 0.10 |
| 2160p | 540p | 180 | 21.1 | 59.7 | 59.7 | 58.8 | 0.15 |
| 2160p | 720p | 180 | 21.6 | 59.7 | 59.7 | 58.0 | 0.15 |
| 2160p | 1080p | 129 | 20.4 | 59.7 | 59.7 | 58.8 | 0.12 |
| 2160p | 1440p | 72 | 20.7 | 59.7 | 59.7 | 56.8 | 0.12 |
| 2160p | 2160p | 32 | 22.8 | 59.7 | 59.7 | 58.8 | 0.17 |

First frame is the median time from starting an edit to the end of the first Flutter frame with an image. CPU is the median process CPU time per wall second. Both medians cover all eight modes after warm-up. The three rate columns count new preview images per second after the first image. They do not measure monitor scanout. The window was 960 × 540 logical pixels with muted audio and no extra effects or gallery. The video texture itself reached 3840 × 2160.

Original delivered 59.7 updates/s in Reverse and 58.8 in Boomerang on the 4K source. The 4K cache could hold only 32 frames compared with 180 at 540p. This was one run per combination on one GPU. The 56.8 updates/s result at 1440p in Boomerang warrants repeat measurements before ranking resolutions.

In a separate editor run the source player switched between 540p and 1080p. Speed & Time switched from 1080p to 720p during playback, produced a 3840 × 2160 PNG on pause, resumed at 720p and switched to Original. A Speed Ramp combined with the Directed by... preset produced identical SHA-256 hashes for the two exports with Performance and Original selected. Both files contained 1920 × 1080 HEVC video at 60 fps and AAC audio. The test machine had no audio output device available for a listening check.

To reproduce, follow the PowerShell example in the benchmark and set `PAM_PREVIEW_QUALITY` to `performance`, `balanced`, `high`, `ultra` or `original`. Use a separate report path for each combination. Rebuild the regular Windows app after running the benchmark.

## Timeline thumbnail conversion

On December 16, 2026, the [conversion test](../test/timeline_frame_reader_test.dart) ran in Flutter 3.47.1 debug test mode on Windows 10.0.26300 and an i7-13700K. FFmpeg 7.0.1 generated 64 frames of 1080p60 `testsrc2` and scaled them to 160 × 90 BGRA before timing began. One warm-up strip verified pixel equality after PNG conversion. Each measured run processed all 64 tiles in sequence.

| Run | BGRA to image (ms) | PNG encode (ms) | PNG decode (ms) | PNG round trip per tile, p95 (ms) |
| --- | ---: | ---: | ---: | ---: |
| 1 | 10.19 | 38.73 | 18.22 | 1.08 |
| 2 | 9.97 | 38.05 | 17.53 | 0.99 |
| 3 | 9.96 | 37.44 | 16.72 | 0.93 |

The median combined encode and decode time was 55.59 ms per strip. The 64 PNGs occupied 379,867 bytes compared with 3,686,400 bytes of raw pixels. These are sequential elapsed times on one synthetic input. They exclude video decoding, seeking, caching, layout and painting. Measure real gallery and editor frame delivery in a release build before changing the thumbnail format.

```powershell
flutter test --no-pub --reporter expanded --dart-define=PAM_BENCH_THUMBNAILS=true test/timeline_frame_reader_test.dart
```
