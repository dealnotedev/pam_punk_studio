# Text, Stickers and Fun for Pam Punk Studio

December 15, 2026 · Windows x64 · Research against `fceef1d` · [Implementation plan](studio-implementation-plan.md) · [Run the lab](../tools/studio_lab/README.md)

**Build the three tools around one timed scene.** Use Flutter to lay out captions and draw stickers. Keep the source in the existing player. For export, start with pre-rendered transparent art over CPU video frames and keep hardware encoding. A one-click Fun action should create editable elements that use the same clock. Start with a punch zoom and sound. Introduce effects that extend the clip once duration and audio can be mapped throughout the app.

[Watch the 3.5-second example with sound](images/studio-demo.mp4) · [Inspect four frames](images/studio-sequence.png) · [Open the editor source](../tools/studio_lab/editor.dart)

![Experimental editor with a draggable caption and burst over the original arcade fixture](images/studio-editor.png)

## Try it

On the research machine, open `build/studio_lab/windows/OverlayLab.exe` and keep the files beside it. The lab has its own entry point and a generated arcade scene. Drag the caption or the OOF! burst, edit the text, toggle the sticker, scrub, or compare Off, Punch and Hang time. **Save MP4** writes a new 720 × 1280 HEVC file with AAC. Pick an unused filename. The interactive preview is silent. No account, media catalog, personal recording or posting service is involved.

The Windows executable was built in an ignored directory. The [build script](../tools/studio_lab/build_lab.ps1) recreates it from the matching SDK and existing Windows Release. Automated UI tests exercised editing, dragging, the switch, playback, reset and resizing. A separate release process completed a headless export. Opening the native save dialog and measuring a visible Windows player with real footage remain integration checks.

## What changed the decision

| Question | Observation | Decision |
| --- | --- | --- |
| Do we need a specialized timeline index? | Scanning 64 visible items took 2.42 µs per sampled position. | Use an ordered immutable list. Optimize drawing first. |
| Should all art become bitmaps? | A retained picture matched the direct reference on sampled poses. Caching the complex burst helped crowded scenes. | Retain text as a picture and cache sticker rasters near display size. |
| Can the current release render a decorated clip? | Its FFmpeg accepted fully drawn RGBA frames and a pre-mixed WAV. Its build lacks `overlay`, `drawtext` and `amix`. | Use the full Canvas route as a reference. Add CPU overlay and audio filters in an isolated runtime build before shipping. |
| Is a CUDA compositor required? | Two overlays gave 138.84 fps on CPU + NVENC and 140.73 on CUDA + NVENC. Eight layers reversed the order. A separate hardware-decode chain exposed padded geometry. | Defer a dedicated GPU compositor. Preserve Fast hardware encoding and the existing undecorated fast path. |
| Can an effect be a single command? | The same marker drove zoom, audio ducking, impact and a 15-frame hold. The hold changes stream length, progress and budgets. | Expose one action with editable children. Give time-changing recipes a separate release gate. |

## 1. Text and sticker rendering

The [Flutter harness](../tools/studio_lab/flutter/README.md) kept text shaping and geometry warm, animated size, position and rotation, forced rasterization and read back full RGBA pixels. The first run measured 3,060 frames across three sizes. A second 1,260-frame run tested a mixed strategy against the original methods. Times below are from the second run at 1080 × 1920, in milliseconds per frame.

| Caption + stickers | Direct p50 | Picture p50 | 1× images p50 | Pictures for text, images for stickers p50 / p95 |
| --- | ---: | ---: | ---: | ---: |
| 1 + 1 | 6.46 | 6.11 | 6.61 | **5.75 / 8.32** |
| 1 + 9 | 17.83 | 14.80 | 11.94 | **11.47 / 12.73** |
| 1 + 29 | 50.91 | 52.24 | 27.73 | **26.59 / 37.99** |

The mixed path reduced median time by about 36% for one caption and nine copies of the burst. Ten text-only items favor a picture over rasterizing all text in the first run. Small differences between strategies are noisy. At 2160 × 3840, a blank image alone took 17.13 ms including readback. A full-screen readback on every interactive tick would be expensive.

The harness uses a headless Flutter test engine. It excludes video decoding and desktop presentation. It cannot demonstrate 60 fps playback. Repaint a [CustomPainter](https://api.flutter.dev/flutter/rendering/CustomPainter-class.html) from a clock without rebuilding the whole editor. A [Flutter texture](https://api.flutter.dev/flutter/widgets/Texture-class.html) can update independently, so compare visible frame numbers with overlay ticks on the real Windows surface. Measure UI and raster work using [FrameTiming](https://api.flutter.dev/flutter/dart-ui/FrameTiming-class.html) in a [profile build](https://docs.flutter.dev/perf/ui-performance).

### Text

The [prototype](../tools/studio_lab/flutter/art.dart) uses the Studio font, a shaped caption, a highlighted last word and a beveled panel. The input is editable. The demo currently fits a single line by scaling. Production needs line breaking, size limits, fallback, glyph coverage and consistent stroke padding. Cache shaping by text, font identity, style and layout width. Reuse it when only transform or time changes. For reveal effects pre-layout the final string so line breaks stay put.

A separate FFmpeg [drawtext](https://ffmpeg.org/ffmpeg-filters.html#drawtext) implementation would require FreeType and HarfBuzz in the compact build, plus optional dependencies for fallback and shaping. It would also duplicate the layout contract. The lab tested shared Flutter art and multiple composition routes. It did not time a second font engine. Keep user text out of filter expressions.

### Imported stickers

The [import test](../tools/studio_lab/stickers_test.dart) generated two animated variants of the same original transparent PNG. It decoded frames through Flutter, checked alpha and movement, sought backward over irregular frame boundaries, wrapped to the first frame, and rejected a cache too small for the full sequence. Timings cover 30 reads from in-memory encoded bytes after a warm-up. They exclude fixture creation, file reads, disposal and GPU presentation. [Measurements](../tools/studio_lab/results/imports.csv)

| Asset | Encoded bytes | Frame ends in ms | Decoded RGBA bytes | Decode p50 / p95 ms |
| --- | ---: | --- | ---: | ---: |
| PNG | 25,890 | Static | 270,400 | 0.54 / 0.65 |
| GIF | 58,389 | 100, 400, 500, 510 | 1,081,600 | 0.65 / 1.42 |
| Animated WebP | 103,246 | 100, 400, 500, 666 | 1,081,600 | 1.86 / 2.28 |

The last durations differed in the generated files. Use the actual [frame duration](https://api.flutter.dev/flutter/dart-ui/FrameInfo/duration.html) and [repeat count](https://api.flutter.dev/flutter/dart-ui/Codec/repetitionCount.html). Build cumulative frame ends, sample by layer-local time, stop on a zero-duration hold, and release unused images. Flutter [supports animated GIF and WebP](https://api.flutter.dev/flutter/dart-ui/instantiateImageCodec.html). The UI demo has a built-in burst. File import was tested separately.

A 512 × 512 × 60-frame RGBA sequence needs 60 MiB before overhead. Start with a configurable decoded-byte budget, cap dimensions before decode, downscale for preview, share identical assets, and keep a bounded sliding window for long sequences. Test cold seeking and disposal modes before promising support for arbitrary packs.

## 2. Export paths

[Machine and capability probe](../tools/studio_lab/results/environment.json) · [Benchmark](../tools/studio_lab/export.mjs) · [All 54 measured runs](../tools/studio_lab/results/timings.csv) · [Visibility checks](../tools/studio_lab/results/visibility.csv)

**Setup.** Intel Core i7-13700K, RTX 4080, driver 621.14, Windows x64, Node 22.12.0. Full system FFmpeg 7.0.1 handled this matrix. All routes read generated local H.264 test patterns with software decode, 60 fps, no audio. Six seconds at 1920 × 1080, three at 3840 × 2160 and two at 1080 × 1920. The hardware cases used NVENC HEVC p7 HQ, full-resolution multipass, 12 Mb/s VBR target, 16 Mb/s ceiling, lookahead 32, spatial and temporal AQ and four B-frames. The portrait CPU case used x265 slow CRF 18 and a 12-thread pool. These approximate pieces of the app presets. They bypass the app's selection, retries and upload logic.

**Method.** One warm-up per variant and three measured encodes in changing order. Wall time covers process startup, reads, composition, any pipe writes, encoding and MP4 finalization. Source generation, sprite preparation, subsequent FFprobe reads and verification are excluded. Each input file stayed fixed within its case. The fixed-size artwork covers a smaller area at UHD. Compare methods within a column. Three runs on a shared machine do not resolve small differences reliably.

| Method | 1920 × 1080 NVENC fps | 3840 × 2160 NVENC fps | 1080 × 1920 x265 fps |
| --- | ---: | ---: | ---: |
| Plain encode | 139.59 | 36.51 | 28.49 |
| CPU overlay, two PNGs | 138.84 | 36.12 | 28.25 |
| CPU overlay, eight PNGs | 137.72 | — | — |
| CPU RGB overlay, two PNGs | 139.48 | — | — |
| Stream one 832 × 504 RGBA region | 139.00 | 36.06 | 28.36 |
| Stream a full RGBA canvas | 136.93 | 34.21 | — |
| GPU upload, no overlay | 143.26 | 37.52 | — |
| GPU upload and two CUDA overlays | 140.73 | 37.27 | — |
| GPU upload and eight CUDA overlays | 135.19 | — | — |

The two-layer example brings in an 800 × 160 caption at frame 6 and a 260 × 260 moving sticker at frame 18. Both end six frames before EOF. The eight-layer case adds six bursts. The pipe routes copy the same sprites into a reusable CPU buffer. They measure transport and blending without measuring a Flutter raster pass. The separate integrated test below includes real Flutter drawing.

At 4K the full overlay stream sent **5.97 GB for three seconds**. The cropped region sent 302 MB, a 19.8× reduction. At 1080p it reduced 2.99 GB to 604 MB in six seconds. Static PNGs avoid repeated transfers entirely. A tile may approach the full frame for scattered layers. Partition by visible bounds and time span only when it saves work. Account for shadows, rotation, even chroma coordinates, straight versus premultiplied alpha and transparent margins. Flutter distinguishes [raw straight and premultiplied RGBA](https://api.flutter.dev/flutter/dart-ui/ImageByteFormat.html). Specify the corresponding [overlay alpha mode](https://ffmpeg.org/ffmpeg-filters.html#overlay) and the [raw input format, dimensions and rate](https://ffmpeg.org/ffmpeg-formats.html#rawvideo).

Every output was probed for dimensions, frame count and rate. In seven decorated 1080p variants, six decoded frames around the two onsets and shared end were checked against luma in the plain encode. All 42 checks passed. These are visibility checks, not proof of exact compositing accuracy.

**CUDA finding.** With the full 7.0.1 binary, a trial using hardware decode → `scale_cuda=format=yuv420p` → `overlay_cuda` produced a 1920 × 1088 stream from 1920 × 1080. A trailing forced resize reported the target height but could rescale padded pixels. The measured CUDA cases instead uploaded software-decoded planar frames of the correct visible dimensions. [CUDA overlay](https://ffmpeg.org/ffmpeg-filters.html#overlay_005fcuda) requires CUDA surfaces with compatible formats. The benchmark does not establish the behavior or speed of an all-GPU 9.1 chain. A staged build must repeat the geometry and color checks before enabling one.

## 3. One scene through both renderers

![Decoded frames of the caption, zoom and impact, resumed motion, then the clean ending](images/studio-sequence.png)

The [integration test](../tools/studio_lab/composite_test.dart) joins the saved layer model, Flutter art and the Hang time cue. It starts with a generated 360 × 640 YUV source and 48 kHz mono audio. At 1.4 s the camera reaches 1.35×, the source holds for 15 extra frames, the impact plays and the sticker keeps animating. Both methods write 720 × 1280, 30 fps, x265 veryfast CRF 15, HEVC Main and AAC. The viewing copy is H.264. All reported pixel comparisons use the original HEVC files.

| Route | What it renders | Median / range, ms | Maximum sampled mean RGB error |
| --- | --- | ---: | ---: |
| Canvas + bundled 9.1 | Dart converts the procedural source, Flutter draws camera and artwork, FFmpeg reads complete straight RGBA frames and mixed WAV | **1,308** / 1,295–1,355 | 2.371 / 255 |
| Overlay + full 7.0.1 | FFmpeg scales and holds the source, Flutter streams only a 720 × 624 transparent region, FFmpeg blends and muxes the same WAV | **846** / 822–888 | 2.882 / 255 |

One warm-up and [five timed exports per method](../tools/studio_lab/results/composite.csv), alternating order. Timings include process launch, frame production, readback, transport and encoding. Scene generation and WAV preparation are outside the timer. The first path also retains 13 frames for reference. Different FFmpeg versions, conversion work, interpolation and clip preparation prevent attributing the whole difference to one filter. **Both files had 105 frames and 3.5 s of audio and video.** A separate Windows AOT smoke run of the full Canvas path took 922 ms and also produced 105 frames and 3.5 s per stream. That single observation is outside the timing comparison.

For [13 sampled frames per file](../tools/studio_lab/results/parity.csv), the test compares decoded RGB with the pre-encode Flutter buffer. The highest fraction of individual channel values differing by more than 32 was 0.826% for Canvas and 1.910% for the tile path. Deviations increased during zoom. The reference uses point sampling for pixel art, while the FFmpeg camera stage interpolates bilinearly. Both routes quantize the camera to centered, even offsets. Chroma subsampling, color conversion and compression also affect edges. These are whole-frame values on one SDR scene. Add localized text-edge comparisons and real color metadata tests.

The Canvas route works today because the fixture provides its own video pixels and PCM. The compact CLI lacks a general raw output muxer for feeding arbitrary decoded game footage to that path. Full-resolution readback also scales poorly. The [current runtime](../windows/ffmpeg/build-runtime.sh) needs a deliberate filter change for the proposed production route. Keep the plain NVDEC path untouched for clean clips.

## 4. Timing, Fun and audio

- [Timeline and media clock](studio-timeline-lab.md) — 456 sampled positions at six frame rates and 323 measured FFmpeg timestamps across eight trims. Integer frame sampling avoids cumulative drift. In a separate silent player probe, strict flooring selected the previous tick in 75 of 225 fractional-rate reports. Adding 1 µs only at the native position conversion fixed those samples. The headless process initially crashed during delayed libmpv destruction. The optional clock probe excludes that teardown and cannot establish a desktop defect.
- [Fun recipes and decoded audio](studio-fun-lab.md) — Punch and Hang time were exported with native FFmpeg audio filters and a Dart PCM mix. The compact path took 268 and 261 ms respectively on the smaller 360 × 640 fixture with the lab's lossless ultrafast settings. The synthesized transient peaked 25 samples after its marker. The freeze retained all 15 inserted frames, including tests at clip edges. This validates file timing, not speaker latency.
- Keep the same marker for camera, sticker and [audio delay](https://ffmpeg.org/ffmpeg-filters.html#adelay). Give each group an editable child list. Test source stereo, non-48 kHz audio, silent footage, headroom and seek recovery before shipping [mixing](https://ffmpeg.org/ffmpeg-filters.html#amix). A hold needs a separate output clock and a new duration budget. A simple punch does not.

## Release decision

Proceed with **one editable caption end to end**, then share its placement, timing and undo behavior with Stickers and Fun. The [detailed plan](studio-implementation-plan.md) identifies the files, dependencies, implementation order, effort ranges and pass conditions.

The highest remaining risks are displayed video synchronization on Windows, an isolated 9.1 build with the proposed filters, real gameplay with stereo and HDR, and cancellation or fallback across multi-pass jobs. The lab did not benchmark AMD, Intel graphics, live window presentation, or a full application export of a personal recording. It made no production code, release, backend or account changes.
