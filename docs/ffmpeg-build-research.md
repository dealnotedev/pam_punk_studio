# FFmpeg playback and export on Windows

The gallery, editor and export result dialog use the same [player](../lib/src/editor/source_player.dart). Its [native video decoder](../windows/ffmpeg/pam_preview.c) links to the FFmpeg 9.1 libraries that ship with the export tools. The December 15, 2026 Windows x64 build measured **50.73 MiB** for the entire `ffmpeg` directory, including the decoder, licenses and manifest.

The initial December 9 profile at `980103e` measured **50.38 MiB**, down from **329.19 MiB** for the December 8 Gyan distribution. It included hardware detection, NVENC, Quick Sync, AMF and the x265 encoder used by Quality mode and Fast fallback. [FFmpeg installation in CMake](../windows/CMakeLists.txt#L82) · [Build profile](../windows/ffmpeg/build-runtime.sh) · [Export modes](../README.md#share-a-highlight)

## Windows build and installed files

On a cache miss, CMake downloads and checks SHA-256 for the FFmpeg 9.1, NVIDIA codec headers, and MSYS2 base archives. The build updates a temporary UCRT64 toolchain and installs compiler and codec dependencies through MSYS2's package signature checks. A successful build caches the staged runtime under `build/windows/x64/ffmpeg-runtime/runtime` and removes the temporary work directory. The preparation script checks the cache against the build scripts and file inventory. Each application install replaces the managed `ffmpeg` directory and clears cached files from the previous Gyan fetch. [Preparation and caching](../windows/ffmpeg/prepare-runtime.cmake) · [Install rules](../windows/CMakeLists.txt#L82)

- `ffmpeg/bin/` contains `ffmpeg.exe`, `ffprobe.exe`, `pam_preview.dll`, `pam_rife.dll` and their Windows x64 dependencies. The staging script walks the PE import graph and validates both executables with a system-only `PATH`.
- `ffmpeg/licenses/` contains FFmpeg license files and the installed license files for the external packages supplying runtime DLLs.
- `ffmpeg/BUILD-MANIFEST.txt` records the FFmpeg configuration, staged files, package ownership, and exact versions of the MSYS2 packages used for that build. [Staging and manifest generation](../windows/ffmpeg/stage-runtime.sh)

The December 15 runtime contains two executables and 17 DLLs totaling 52,862,683 bytes. The complete directory measures 53,190,554 bytes. The [install step](../windows/CMakeLists.txt#L102) also removes the old video plugins, their ANGLE libraries, `libmpv-2.dll` and its notices from incremental builds.

The former player and its dependencies occupied 55.59 MiB unpacked and 23.01 MiB compressed in the local 1.5.4 `Release.zip`. These figures sum just the relevant archive entries. The change in total download size also depends on other changes since that release.

On December 15, `dumpbin /dependents` found no remaining direct imports of those DLLs in the Windows Release folder. With `PATH` restricted to the Windows system directory, the bundled FFmpeg decoded the [audio demo](images/sound-demo.mp4) through the ordinary playback filter chain at 0.25×, 0.5×, 1.5× and 2×. This check discarded the PCM output before the audio device.

## Slow motion on export

The export menu offers **No frame generation**, **Smooth (balanced)** and **Smooth (high quality)**. The two smooth options use the RIFE Balanced and Max Quality presets, respectively. Both use a single embedded model. Only the RIFE library needs Vulkan, and it works with either software or hardware HEVC encoding.

### RIFE

The filter accepts `preset=balanced` (the default) or `preset=max_quality`. Each slow section owns its input pair and preset. Balanced predicts a frame at time `t`. Max Quality predicts the same instant again with the sources reversed at `1 − t`, then takes the rounded mean of the RGB values before converting to YUV. Its additional RGB24 buffer costs three bytes per pixel per active section. Recorded frames, identical pairs and detected scene cuts bypass inference.

The [RIFE build recipe](../windows/ffmpeg/rife/prepare.cmake) verifies the SHA-256 hashes of [ncnn](https://github.com/Tencent/ncnn/tree/20261020), its glslang submodule and the [ncnn conversion of RIFE 4.26](https://github.com/styler00dollar/VapourSynth-RIFE-ncnn-Vulkan/tree/c3ec6aabc07c8fa37a4f58d7fed9e2ad1fc1b13f/models/rife-v4.26_ensembleFalse). Visual C++ builds a single x64 DLL with a static runtime, both libraries, the model graph and weights, and the [warp shader](../windows/ffmpeg/rife/warp.comp). It embeds only the standard model. The runtime includes notices for the [original weights](https://github.com/hzwer/Practical-RIFE#trained-model) and the conversion under `licenses/rife/`, and local sources under `licenses/ffmpeg/pamfx/`. The build needs internet access on a cache miss. Export runs offline.

The bridge pads the right and bottom edges of both RGB frames to multiples of 64 to match the model's coarsest scale. It supplies a matching timestep plane, then crops each prediction back to the requested dimensions before converting to YUV. The portrait regression test checks motion, chroma and the cropped corner with 62 pixels of padding on each axis.

The [pamrife filter](../windows/ffmpeg/vf_pamrife.c) loads the DLL beside `ffmpeg.exe` when it encounters the first moving pair. It shares one network across active passes. The [inference library](../windows/ffmpeg/rife/pam_rife.cpp) opens the system Vulkan loader and uses the default hardware device selected by ncnn. Ordinary exports and playback can run without Vulkan. Frames pass through memory with no intermediate image files. See [slow motion on export](speed-and-time.md#smooth-slow-motion-on-export) for eligibility and [the integration test](../test/time_export_test.dart) for timing and motion checks.

#### Preset experiments

These experiments used four Hunt Showdown AV1 recordings at 3840×2160 and about 60 fps on a GeForce RTX 4080. Each scene contributed 57 frames scaled to 1920×1080 with Lanczos. Keeping every fourth or eighth frame left 168 or 196 known frames for comparison across the four scenes.

The table reports the mean absolute error in 8-bit luma, averaged equally across scenes. Lower is better. The motion columns cover pixels where the two retained frames differ by more than 12 luma levels. This test deliberately widens the gap between input frames. Actual slow motion interpolates adjacent frames, so the scores cannot predict perceived smoothness or ghosting in a particular export.

| Method | All, 4× | Motion, 4× | All, 8× | Motion, 8× |
| --- | ---: | ---: | ---: | ---: |
| 4.6 | 16.05 | 21.54 | 20.75 | 25.40 |
| 4.25 Lite | 16.38 | 22.07 | 21.06 | 25.98 |
| 4.26 | 16.22 | 21.75 | 20.87 | 25.62 |
| 4.26 with FP16 arithmetic | 16.27 | 21.84 | 20.96 | 25.75 |
| 4.26 Large | 16.18 | 21.73 | 20.91 | 25.72 |
| 4.26 recursive midpoints | 16.08 | 21.57 | 20.70 | 25.40 |
| 4.26 bidirectional average | 15.82 | 21.23 | 20.34 | 24.99 |

Recursive interpolation repeatedly predicts midpoints, using synthetic pictures as inputs. Bidirectional interpolation predicts the same instant twice, with inputs A and B at time `t` and B and A at `1 − t`. The score averages the two luma predictions. This improved the motion score in every scene at both intervals. Averaging can also soften details or produce double edges when the predictions disagree. The 4.26 Large variant did not consistently improve either score.

A separate end-to-end test exported one second of the first recording through VideoEngine at 1080p60 with HEVC NVENC and AAC. Each cell is a single timed run in seconds, including FFmpeg startup and encoding. The GPU and the driver cache can affect these timings. The resulting clips have 240 and 480 frames and matching audio duration.

| Method | 0.25× | 0.125× |
| --- | ---: | ---: |
| 4.6 | 14.61 | 30.08 |
| 4.25 Lite | 17.09 | 33.81 |
| 4.26 | 16.88 | 33.08 |
| 4.26 with FP16 arithmetic | 18.12 | 31.12 |
| 4.26 bidirectional average | 27.49 | 57.75 |

The bidirectional prototype used for Max Quality reduced motion error by about 2.4% relative to Balanced in the reconstruction test, at 1.63–1.75 times the export time on this clip. Version 4.6 saved 9–13% of export time but retaining both models would add about 10.14 MiB of uncompressed model data. FP16 arithmetic and Lite did not consistently shorten export time.

## December 8 package measurements

The December 8 measurements sum logical file sizes in the local `build/windows/x64/runner/Release` directory and exclude the user thumbnail cache. Whole-build estimates use that day's baseline.

| Contents | Bytes | MiB |
| --- | ---: | ---: |
| December 8 Release build | 449,755,333 | 428.92 |
| Full Gyan `ffmpeg` directory | 345,175,907 | 329.19 |
| `ffmpeg.exe` | 110,590,976 | 105.47 |
| `ffprobe.exe` | 110,374,912 | 105.26 |
| `ffplay.exe` | 112,080,896 | 106.89 |
| `doc/` and `presets/` | 12,050,974 | 11.49 |
| `LICENSE` and `README.txt` | 78,149 | 0.07 |
| Gyan `ffmpeg` directory with selective installation | 221,044,037 | 210.80 |
| December 8 Release estimate with selective Gyan installation | 325,623,463 | 310.54 |
| Experimental software-only FFmpeg binaries | 51,386,316 | 49.01 |
| December 8 Release estimate with software-only binaries | 155,965,742 | 148.74 |

The full Gyan distribution accounted for 76.7% of the measured December 8 Release build. Keeping its two executables, `LICENSE`, and `README.txt` would have saved 118.38 MiB, or 27.6% of that build. The original Gyan archive was 36,671,021 bytes (34.97 MiB). [Gyan 9.1 release](https://github.com/GyanD/codexffmpeg/releases/tag/9.1)

FFmpeg was also compressed separately using 7-Zip 25.01 with the same settings for each package (`a -t7z -mx=5 -mmt=2`). The full directory compressed to 83.62 MiB, the four Gyan files to 55.09 MiB, and the experimental software-only binaries to 10.16 MiB.

The experimental software-only package contained two EXE files and 14 DLLs. Its largest files were `libx265-217.dll` (21.61 MiB) and `avcodec-63.dll` (16.41 MiB). The total includes all imported third-party DLLs, including the MinGW UCRT64 dependencies and the AV1 decoder. The estimated software-only saving was 280.18 MiB (65.3% of the measured Release) before adding licenses and notices. [x265 package file list](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-x265)

## FFmpeg components used by the app

| Scenario | FFmpeg components |
| --- | --- |
| Opening a clip | `ffprobe.exe` returns JSON. The app reads the duration, stream codec, audio presence, coded dimensions, frame rate, bitrate, sample aspect ratio, display matrix, rotation, and flags for attached pictures and thumbnails. [Clip probing](../lib/src/media/video_engine.dart#L437) · [FFprobe JSON documentation](https://ffmpeg.org/ffprobe.html#json) |
| Gallery covers and timeline frames | Video decoding, seeking, the `scale`, `setsar`, and `pad` filters, the `mjpeg` encoder, the `image2pipe` muxer, and the `file` and `pipe` protocols. The JPEG path tries GPU decoding first for AV1 and tries it as a fallback for other formats. [JPEG generation](../lib/src/media/video_engine.dart#L604) · [CPU scaling and padding](../lib/src/media/video_engine.dart#L1386) |
| Hardware probes | The decoder probe initializes CUDA or D3D11VA, then reads `lavfi` `nullsrc`. The encoder probe encodes `lavfi` `testsrc2` with `hevc_nvenc`, `hevc_qsv`, or `hevc_amf`. Both write to `null`. The generated video uses the `wrapped_avframe` decoder, and the decoder probe also uses the `null` muxer's default `wrapped_avframe` encoder. [Probe commands](../lib/src/media/video_engine.dart#L349) · [lavfi source](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavdevice/lavfi.c#L270-L288) · [`null` muxer source](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavformat/nullenc.c#L27-L35) |
| Fast export | HEVC via NVIDIA NVENC, Intel Quick Sync, or AMD AMF, selected by a test encode. Supported NVIDIA clips can decode with CUDA and run `scale_cuda` and `pad_cuda` before encoding. Sources that carry rotation use CPU filtering. The engine can retry with fewer GPU dependencies and switch to x265 if hardware encoding fails or cannot meet the size budget. [Encoder selection](../lib/src/media/video_engine.dart#L322) · [Export retries](../lib/src/media/video_engine.dart#L748) · [Frame path selection](../lib/src/media/video_engine.dart#L881) · [Video filters](../lib/src/media/video_engine.dart#L1134) |
| Quality export | x265 `slow`, capped CRF or two passes with shared statistics, with GPU decoding when available. The first pass uses the `null` muxer. [Export command](../lib/src/media/video_engine.dart#L895) · [x265 parameters](../lib/src/media/video_engine.dart#L989) |
| Video export stages | `setpts`, `fps`, `trim`, and `atrim` align and trim pre-roll. The CPU video filters use `scale`, `setsar`, and `pad`. The first audio track uses `aac` when present. Final output uses `mp4` with `hvc1` and `+faststart`. File access and progress reporting use `file` and `pipe`. [Export arguments](../lib/src/media/video_engine.dart#L895) · [Pre-roll handling](../lib/src/media/video_engine.dart#L1134) |
| Audio-only export | The `mp3` muxer writes audio encoded by `libmp3lame`. The `wav` muxer uses the built-in `pcm_s16le` encoder. Both formats use the edited soundtrack without encoding video. |
| Text layers | Flutter rasterizes transparent crops with the preview renderer. Each layer supplies an `image2pipe` PNG stream. `setpts` holds the still part between animation frames. The `overlay` filter runs after scaling and cropping on the CPU, with hardware encoding still available. Both passes and retries reuse the temporary streams. [Layer preparation](../lib/src/media/video_overlay.dart) · [Frame sampling](../lib/src/editor/text/caption_export.dart) |
| Effects | The local [`pamfx` filter](../windows/ffmpeg/vf_pamfx.c) reads [frame parameters](../lib/src/media/video_effects.dart) from the private export directory. It processes RGB0 in parallel after crop and scale, before foreground overlays. The build registers it in an isolated source copy and stages the C source and recipes in `ffmpeg/licenses/ffmpeg/pamfx`. [Measurements and reproduction](effects.md) |
| Video playback | [FrameDecoder](../lib/src/editor/time/frame_decoder.dart) loads `pam_preview.dll` on a worker isolate. The DLL uses the bundled libavformat, libavcodec, libswscale and libavutil. D3D11VA decoding and [D3D11 processing](../windows/ffmpeg/pam_surface.h) feed a shared DXGI texture to Flutter. Unsupported inputs or devices fall back to software decoding. [Preview quality](preview-quality.md) |
| Audio playback | [LinearPcm](../lib/src/editor/time/linear_pcm.dart) reads the first audio track as 48 kHz stereo PCM through a continuous FFmpeg pipe. The `atempo` filter preserves pitch when changing the monitoring speed during ordinary playback. [The audio worker](../lib/src/editor/time/live_audio_worker.dart) mixes sound cues and feeds the Windows audio device. |
| Speed & Time | The player reuses the video decoder and streams speed edits through the same audio filters as export. It reads [cached audio pages](../lib/src/editor/time/live_pcm.dart) for ramps and reverse playback. [TimeFilters](../lib/src/media/time_filters.dart) uses [pamloop](../windows/ffmpeg/vf_pamloop.c) for large reverse and repeat intervals. Slow motion can repeat frames or use [pamrife](../windows/ffmpeg/vf_pamrife.c) on export. [Timing and measurements](speed-and-time.md) |
| Sound FX | The local runtime decodes MP3 and WAV imports to signed 16-bit stereo PCM. [AudioMix](../lib/src/media/audio_mix.dart) prepares a single sound track with an optional gain envelope. FFmpeg handles resampling, ducking, mixing, limiting and AAC encoding. [Validation](sound-fx.md) |
| Animated stickers | The bundled `concat` and `png_pipe` demuxers read a generated list of transparent frames. Entrance and exit transforms get separate samples. The repeating section reuses one PNG per distinct frame. Durations are differences between rounded output timestamps, keeping fractional rates aligned across loops. Input names are generated by the encoder. [Runtime tests](../test/caption_export_test.dart) |

The app looks for both command-line tools in `ffmpeg/bin/` or `ffmpeg/`. Keep `pam_preview.dll` and its dependencies beside `ffmpeg.exe`. Flutter displays the frames, so the package omits `ffplay.exe`. The app passes `-preset slow` directly to the x265 library, so the package can also omit the `presets/` and `doc/` directories. [Binary discovery](../lib/src/media/video_engine.dart#L339) · [libx265 implementation](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavcodec/libx265.c#L255-L281) · [FFmpeg preset files](https://ffmpeg.org/ffmpeg.html#Preset-files)

## Current FFmpeg profile

The two utilities share one set of FFmpeg libraries. The profile keeps FFmpeg's built-in demuxers, decoders, parsers, and bitstream filters, with output restricted to `mp4`, `mp3`, `wav`, `null`, `image2pipe` and `s16le` and protocols to `file` and `pipe`. It enables nine encoders for the app and its probes (`pcm_s16le`, `aac`, `libmp3lame`, `mjpeg`, `libx265`, `hevc_nvenc`, `hevc_qsv`, `hevc_amf`, and `wrapped_avframe`). It keeps `libavdevice` with `lavfi`, `nullsrc`, `testsrc2`, and the `wrapped_avframe` decoder for startup detection. It includes `scale`, `setsar`, and `pad` for CPU processing, `setpts` and `fps` for pre-roll, `aresample` for audio conversion, and `premultiply_dynamic` for alpha format negotiation. FFmpeg `configure` adds common CLI filters, including `trim`, `atrim`, and autorotation, and includes MP4 dependencies through `mov_muxer`. The build checks the resulting configuration before compiling. [Build profile and configuration checks](../windows/ffmpeg/build-runtime.sh) · [FFmpeg 9.1 dependency graph](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure#L3750-L4225) · [Alpha format negotiation](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavfilter/formats.c#L360-L431)

For MP3 export the [toolchain](../windows/ffmpeg/prepare-runtime.cmake) installs `mingw-w64-ucrt-x86_64-lame`. The [build](../windows/ffmpeg/build-runtime.sh) enables `--enable-libmp3lame` and checks the MP3 encoder and both audio muxers before compilation. The [staging script](../windows/ffmpeg/stage-runtime.sh) follows DLL imports to package `libmp3lame-0.dll` and its dependency `libmpg123-0.dll` and records both package versions in `BUILD-MANIFEST.txt`.

The profile enables CUDA/NVDEC and D3D11VA decoding for compatible formats, including AV1. It builds the NVIDIA path with `nv-codec-headers`, NVENC, and Clang-compiled `scale_cuda` and `pad_cuda`. Intel Quick Sync uses the oneVPL dispatcher. AMD AMF uses the AMF headers and the installed driver runtime. [Decoder and hardware dependencies](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure#L3216-L3265) · [Hardware filters and encoders](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure#L3404-L3514) · [oneVPL configuration](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure#L6969-L6996)

The file picker and gallery accept MP4/M4V/MOV, MKV/WebM, AVI, WMV, MPEG/MPG, MTS/M2TS/TS, and FLV. Their main demuxers are `mov`, `matroska`, `avi`, `asf`, `mpegps`, `mpegts`, and `flv`. Passing a file path as a command-line argument also accepts other extensions. Files with the same extension can contain different codecs. MP4 and MKV can contain H.264, HEVC, or AV1. AVI can contain MPEG-4 Part 2 or MJPEG. `ffprobe` can use parsers and decoders to determine stream properties from headers and packets. Verify both metadata and frame extraction. [Supported extensions](../lib/src/gallery/gameplay_recording_library.dart#L6) · [Command-line argument](../lib/src/app/pam_punk_studio_app.dart#L37) · [FFmpeg demuxers](https://ffmpeg.org/ffmpeg-formats.html#Demuxers) · [Input stream analysis in FFmpeg 9.1](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavformat/demux.c#L2480-L2525)

The profile uses `libdav1d` for software AV1 decoding. NVIDIA Highlights can record in AV1. FFmpeg 9.1's built-in `av1` decoder requires hardware acceleration, and 4K recordings need testing with both the hardware and software paths. [AV1 recording in NVIDIA Highlights](https://www.nvidia.com/en-gb/geforce/release-notes/NVAPP/10_0_1/Web/nvapp-v10_0_1-web-release-highlights/) · [AV1 decoder in FFmpeg 9.1](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavcodec/av1dec.c#L665-L676)

Library autodetection is disabled. The profile explicitly enables `zlib`, `bzlib`, and `lzma`, including compression support for Matroska tracks through `zlib` and `bzlib`. Narrowing the input components further would require testing a representative set of recordings. [Matroska decompression](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavformat/matroskadec.c#L1600-L1650)

`--enable-gpl --enable-libx265` keeps Quality and the software fallback for Fast. The `configure` script locates x265 through `pkg-config`, and the package ships the x265 DLL from MSYS2 UCRT64. An 8-bit-only x265 build with `HIGH_BIT_DEPTH=OFF` and `ENABLE_CLI=OFF` is a candidate for further measurement because the editor passes `yuv420p` to x265. Keep 10-bit source decoding and measure size optimizations against export speed. [Configure check for x265](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure#L7106-L7107) · [x265 package for MSYS2 UCRT64](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-x265) · [x265 settings](https://github.com/Multicorewareinc/x265/blob/master/source/CMakeLists.txt#L716-L735) · [Export pixel formats](../lib/src/media/video_engine.dart#L943)

## December 9 compact runtime verification

A clean Flutter Windows Release build prepared and installed the runtime from source. A second CMake install reused the runtime cache and removed test files representing a leftover `ffplay.exe`, documentation, and the old Gyan FetchContent directory. The temporary MSYS2 and FFmpeg build files were removed. Replacing the FFmpeg directory in the existing local Release reduced its unpacked size from 405.08 MiB to 126.28 MiB, excluding the user thumbnail cache. [Install and cleanup rules](../windows/CMakeLists.txt#L82)

An integration harness exercised `VideoEngine` using the staged FFmpeg runtime and a system-only `PATH` on an RTX 4070 Ti SUPER with NVIDIA driver 610.88. Four NVENC exports matched the Gyan outputs byte for byte. The cases covered H.264 scaling, CUDA padding, a rotated source, and 10-bit AV1. Capped CRF and two-pass x265 export, software and GPU AV1 thumbnails, metadata reads, and gallery covers also passed. Quick Sync and AMF compiled and still need testing on Intel and AMD hardware. [Hardware detection](../lib/src/media/video_engine.dart#L313) · [Export arguments](../lib/src/media/video_engine.dart#L895)

## December 8 software-only experiment

Before Fast export was added, the two-file Gyan runtime and the experimental DLLs passed the same `VideoEngine` checks on 15 synthetic clips. Each passed utility discovery, metadata reads, JPEG extraction for timeline frames and gallery covers, 15 CRF exports, and 15 two-pass exports. The tests checked duration, dimensions, audio presence, progress for each pass, and HEVC with the `hvc1` tag. Exports from the build with shared DLLs ranged from 4,455 to 80,750 bytes. The tests ran through Dart on a local Windows machine with `PATH` restricted to Windows system directories.

The sample set included MP4 with AV1/AAC, MP4 with 10-bit AV1, MP4 with H.264/AAC and a Cyrillic filename, MOV with H.264/AAC and 90° rotation, WebM with VP9 and no audio, MKV with 10-bit HEVC/Opus, AVI with MPEG-4 Part 2/MP3, FLV with MP3, MPG with MPEG-2/MP2, TS with H.264/AAC, WMV2/WMA, H.264 with a 5:4 sample aspect ratio, H.264 with an attached cover image, ProRes 4444 with an alpha channel, and a variable-frame-rate clip.

In the experimental build, `-encoders` listed three encoders (`aac`, `libx265`, and `mjpeg`), and `-protocols` listed two protocols (`file` and `pipe`). The export log for 10-bit AV1 confirmed software decoding through `libdav1d` and HEVC encoding through `libx265`.

The software-only experiment used FFmpeg 9.1 in MSYS2 UCRT64. The package versions were GCC 16.2.0-7, NASM 3.02-1, x265 4.3-1, dav1d 1.5.5-1, zlib 1.4-2, bzip2 1.0.8-4, and xz 5.8.5-1. The SHA-256 of `ffmpeg-9.1.tar.xz` is `1A4D394AE63D190A526CD052EB4415C156B5C5E2DF37EFAB41A7DE0B8FDE2433`. This is the historical command used to measure that package. [FFmpeg 9.1 source archive](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz) · [Building in MSYS2](https://ffmpeg.org/platform.html#Native-Windows-compilation-using-MSYS2)

```sh
../ffmpeg-9.1/configure --prefix="$PWD/install" \
  --enable-shared --disable-static --disable-autodetect \
  --enable-gpl --enable-version3 --enable-libx265 --enable-libdav1d \
  --enable-zlib --enable-bzlib --enable-lzma \
  --disable-ffplay --disable-doc --disable-debug --disable-network \
  --disable-avdevice --disable-devices \
  --disable-encoders --enable-encoder=libx265,aac,mjpeg \
  --disable-muxers --enable-muxer=mp4,null,image2pipe \
  --disable-protocols --enable-protocol=file,pipe \
  --disable-filters --enable-filter=scale,setsar,pad,fps,aresample,premultiply_dynamic
make -j16
make install
```

The measured files were `ffmpeg.exe`, `ffprobe.exe`, and the DLLs in their verified dependency tree.

- FFmpeg DLLs include `avcodec-63.dll`, `avfilter-12.dll`, `avformat-63.dll`, `avutil-61.dll`, `swresample-7.dll`, and `swscale-10.dll`.
- External codec and compression DLLs include `libx265-217.dll`, `libdav1d-7.dll`, `libbz2-1.dll`, `liblzma-5.dll`, and `libz-1.dll`.
- MinGW runtime DLLs include `libgcc_s_seh-1.dll`, `libstdc++-6.dll`, and `libwinpthread-1.dll`.

## Verification for a GPU-capable replacement

- Open current NVIDIA Highlights and OBS recordings, generate their covers and timeline frames, and export them. The minimum comparison set includes H.264/AAC, HEVC/AAC, AV1 with software decoding, WebM with VP9/Opus, MOV with PCM audio or rotation, and one sample each for AVI, WMV, MPEG-PS, MPEG-TS, and FLV. Include a clip without audio, a clip with a nonstandard sample aspect ratio, a clip with attached cover art, a variable-frame-rate clip, and a path containing spaces or Cyrillic characters. [Stream and parameter selection](../lib/src/media/video_engine.dart#L437)
- Test encoder and decoder detection on NVIDIA, Intel, and AMD, including a host that falls back to software. Check GPU decoding for AV1, CUDA scaling with and without padding, rotated sources using CPU filters, bitrate retries, and fallback from Fast to Quality. [Hardware probe test cases](../test/hardware_detection_test.dart) · [Export test cases](../test/export_session_test.dart)
- After a Windows x64 build, run `flutter test --dart-define=PAM_TEST_CAPTION_EXPORT=true test/caption_export_test.dart`. The tests use a full FFmpeg on PATH to create a synthetic source and read the final pixels. The project's compact runtime encodes the trimmed clip with overlapping text, audio, fades and a still interval. Checks cover two-pass x265 and a vertical crop using the detected encoder.
- With full FFmpeg and FFprobe on PATH, run `flutter test --dart-define=PAM_TEST_SOUND_EXPORT=true test/sound_export_test.dart`. The [audio export test](../test/sound_export_test.dart) uses the bundled encoder and checks that MP3 and WAV each have a single 48 kHz stereo stream. It decodes the files to verify the cut length, delayed source audio, slow motion, ducking and a sound layer with the source muted.
- Check capped CRF, both x265 passes with shared statistics, a retry that reuses the first-pass statistics, and cancellation. Verify the `hvc1` tag, trimmed duration, audio sync, progress reporting, and a file size below 20,000,000 bytes. [Export and retry handling](../lib/src/media/video_engine.dart#L748)
- Install the candidate archive on a clean Windows x64 machine without MSYS2 or a system-wide FFmpeg installation. Check `ffmpeg/bin/ffmpeg.exe -hide_banner -filters` for `atempo`, `pamfx`, `pamloop` and `pamrife`. Check `-h filter=pamrife` for both presets. Play a gallery preview, seek in the editor, change speed, pause and resume, then play the finished export. Repeat with software decoding. Export a slow section with each supported mode. Measure export times for the same clips. [Moving the Release build](../README.md#build) · [Building FFmpeg for Windows](https://ffmpeg.org/platform.html#Windows)

## Distribution

The profile enables GPL version 3 or later with `--enable-gpl --enable-version3`. When publishing the binaries, distribute the staged licenses and manifest and make the corresponding source for FFmpeg, x265, and the included components available alongside the release, including the applicable patches and build scripts. Use `ffmpeg/BUILD-MANIFEST.txt` to identify the exact packages used. The licenses for the distributed components define the scope of the corresponding source. [Build flags](../windows/ffmpeg/build-runtime.sh) · [FFmpeg 9.1 license](https://github.com/FFmpeg/FFmpeg/blob/n9.1/LICENSE.md) · [x265 license](https://github.com/Multicorewareinc/x265/blob/master/COPYING) · [GNU GPLv3, Section 6](https://gcc.gnu.org/onlinedocs/libstdc++/manual/manual/appendix_gpl.html)
