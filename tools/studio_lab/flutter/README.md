# Text and sticker rendering experiment

Retain a `ui.Picture` for shaped captions and cache complex stickers as tightly
cropped images. A follow-up experiment tested this combination in the same
offscreen harness. Check it again in a Windows profile build with the player
running. These measurements do not establish a live playback rate.

![Beveled title with highlighted final word](assets/caption.png)
![Original comic reaction](assets/sticker.png)

## Reproduce

From the repository root with the project's Flutter dependencies already installed,
run the checks alone or include the benchmark with the second command.

```powershell
flutter test --no-pub tools/studio_lab/flutter/render_test.dart -r expanded
flutter test --no-pub --dart-define=STUDIO_SAMPLES=60 tools/studio_lab/flutter/render_test.dart -r expanded
flutter test --no-pub --dart-define=STUDIO_MIXED=true --dart-define=STUDIO_SAMPLES=60 tools/studio_lab/flutter/render_test.dart -r expanded
```

All commands generate transparent PNGs in `build/studio_lab/flutter/`. The
benchmark also writes `frames.csv` with one row per timed frame, `summary.csv`
and `quality.csv` there. The small [timing snapshot](summary.csv) and
[pixel comparison](quality.csv) beside this README record the measured run.
The default art uses the project's Chakra Petch Studio Bold Italic and theme
colors. Tests check transparent edges, opaque coverage, a changed pose after
advancing the playhead, repeatability after seeking back and a bounded average
pixel error for each alternative.

## Measurement

Windows x64, Intel Core i7-13700K, Flutter 3.47.1, Dart 3.13.1, December 15,
2026. The headless Flutter test process took 99 seconds for all three tests.
There were 51 cases with 8 warm-up frames and 60 measured frames each,
for 3,060 observations. Each variant saw the same sampled times from 0 to
59/60 seconds. The order rotated each frame. Percentiles use nearest rank.
The synthetic [scene](scene.dart) animates position, rotation and size. Extra
instances reuse the same two artworks. This stresses overdraw and transform
costs. Unique assets, cache churn, import and font loading need separate tests.

| Path | Reused work |
| --- | --- |
| Direct | TextPainter layout and vector geometry, redrawn on each frame |
| Picture | Retained drawing commands replayed under each transform |
| Sprite | One 800×160 caption and one 260×260 sticker with bilinear sampling |
| Sprite 2× | The same artwork rasterized at twice the width and height |

[Timing code](measure.dart) measures command recording, awaiting
`Picture.toImage`, then awaiting a full premultiplied RGBA readback with
`Image.toByteData`. This forces an observable raster result. Work can shift
between the last two stages, so compare total time. Stage medians need not
sum to the median of totals. Setup, asset preparation, disposal, PNG compression,
decoding video, compositing against video, input, presentation and encoding
are outside the timed interval. This is a single debug test run. Small
differences and tail estimates from 60 frames deserve a second run on target
hardware before setting thresholds.

### Total milliseconds per frame, p50 / p95

| Output | Captions + stickers | Direct | Picture | Sprite | Sprite 2× |
| --- | ---: | ---: | ---: | ---: | ---: |
| 720×1280 | 1 + 9 | 10.84 / 12.79 | 7.74 / 12.36 | 5.18 / 7.00 | 5.52 / 7.41 |
| 1080×1920 | 1 + 1 | 6.51 / 8.99 | 6.39 / 7.89 | 6.36 / 7.83 | 6.70 / 8.30 |
| 1080×1920 | 1 + 9 | 17.91 / 19.83 | 14.32 / 18.75 | 11.35 / 12.90 | 11.71 / 13.32 |
| 1080×1920 | 10 + 0 | 14.89 / 19.67 | 12.08 / 16.45 | 16.82 / 22.19 | 17.65 / 24.14 |
| 1080×1920 | 1 + 29 | 45.80 / 58.36 | 44.67 / 57.55 | 24.71 / 37.12 | 25.27 / 41.18 |
| 2160×3840 | 1 + 9 | 47.83 / 53.16 | 46.75 / 50.50 | 45.71 / 47.97 | 46.19 / 53.79 |

At 1080×1920, sprites saved 6.55 ms at the median with nine stickers, while
picture replay beat sprites by 4.74 ms for ten captions. At two layers the
best three medians differ by under 0.15 ms. The blank-frame baseline alone
cost 1.94, 4.15 and 17.13 ms at the three sizes. At 2160×3840 the median
readback alone was 17.03 ms for a blank image. Keep full-frame readback out
of interactive playback. For export, try caching bounded assets and animating
their placement downstream before streaming full transparent frames.

### Follow-up at 1080 × 1920

The third command adds a mixed path at a single size. It measured 1,260 more
frames with the same warm-up and rotating order. These results compare
methods **within the second run**. The mixed path replays the original
caption picture and uses the 1× image for the burst.

| Caption + stickers | Direct p50 | Picture p50 | Sprite p50 | Mixed p50 / p95 |
| --- | ---: | ---: | ---: | ---: |
| 1 + 1 | 6.46 | 6.11 | 6.61 | 5.75 / 8.32 |
| 1 + 9 | 17.83 | 14.80 | 11.94 | 11.47 / 12.73 |
| 1 + 29 | 50.91 | 52.24 | 27.73 | 26.59 / 37.99 |

Times are in ms, including readback. The [timings](mixed-summary.csv)
also include a ten-caption control. With no stickers, picture and mixed
execute equivalent draws and measured 11.67 and 14.05 ms. This illustrates
how much the harness can vary. The stronger result is the repeated advantage
of caching complex stickers. On the [sampled pose](mixed-quality.csv) the
mixed path had 0.753 RGBA MAE, with 2.70% of covered pixels over the
16-level threshold. The caption stayed at vector precision.

## Fidelity and cache policy

At 0.31 s the reference was direct painting of one caption and one sticker.
The comparison uses the union of pixels with nonzero alpha across both images.
MAE averages absolute byte differences over all four premultiplied channels.
The other metric counts pixels with any channel differing by more than 16.

| Width | Picture MAE | Sprite MAE | Sprite 2× MAE | Sprite pixels over 16 | Sprite 2× pixels over 16 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 720 | 0 | 2.12 | 2.88 | 8.63% | 9.92% |
| 1080 | 0 | 2.38 | 1.47 | 9.15% | 5.52% |
| 2160 | 0 | 3.72 | 1.20 | 12.40% | 3.98% |

Picture replay matched the sampled reference at every tested size. A larger
sprite helped at high resolution and increased error at 720 pixels wide.
Choose a raster size near the projected size, regenerate on large scale
changes, invalidate on content or style edits and retain on motion alone.
The two uncompressed RGBA images require 782,400 bytes at 1× and 3,129,600
bytes at 2× before allocator and texture overhead. Budget by bytes and
release evicted images. Animated stickers should also key their cached frame
by animation time. This run animates static artwork and does not measure
GIF or WebP decoding, perceptual quality over time or final encoded pixels.
