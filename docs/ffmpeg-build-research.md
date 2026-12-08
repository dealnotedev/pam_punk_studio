# Reducing the FFmpeg package size in Pam Punk Studio

Windows x64 Release build study from December 8, 2026.

An experimental build of `ffmpeg.exe` and `ffprobe.exe` using shared DLLs takes up **49.01 MiB**, compared with **329.19 MiB** for the current FFmpeg distribution. It would reduce the unpacked Windows Release build from about **429 MiB to 149 MiB**. A simpler option is to keep the two current Gyan 9.1 executables along with `LICENSE` and `README.txt`. This brings the Release build down to **310.54 MiB**. [FFmpeg installation in CMake](../windows/CMakeLists.txt#L60)

## Package size breakdown

These measurements sum the logical file sizes in the local `build/windows/x64/runner/Release` directory and exclude the user thumbnail cache.

| Contents | Bytes | MiB |
| --- | ---: | ---: |
| Current Release build | 449,755,333 | 428.92 |
| Current `ffmpeg` directory | 345,175,907 | 329.19 |
| `ffmpeg.exe` | 110,590,976 | 105.47 |
| `ffprobe.exe` | 110,374,912 | 105.26 |
| `ffplay.exe` | 112,080,896 | 106.89 |
| `doc/` and `presets/` | 12,050,974 | 11.49 |
| `LICENSE` and `README.txt` | 78,149 | 0.07 |
| `ffmpeg` directory with selective installation | 221,044,037 | 210.80 |
| Release build with selective installation | 325,623,463 | 310.54 |
| Experimental Windows x64 FFmpeg binaries | 51,386,316 | 49.01 |
| Estimated Release build with the experimental binaries | 155,965,742 | 148.74 |

FFmpeg accounts for 76.7% of the Release build. Selective installation reduces the full build by 27.6%. The Gyan archive that CMake downloads is 36,671,021 bytes (34.97 MiB). Keeping the current URL means the first build downloads the same archive. The size of the archive users receive depends on the compression settings. [Current FetchContent configuration](../windows/CMakeLists.txt#L60) · [Gyan 9.1 release](https://github.com/GyanD/codexffmpeg/releases/tag/9.1)

FFmpeg was also compressed separately using 7-Zip 25.01 with the same settings for each package (`a -t7z -mx=5 -mmt=2`). The full directory compresses to 83.62 MiB, the four Gyan files to 55.09 MiB, and the experimental binaries to 10.16 MiB. The custom build saves 73.46 MiB with these settings.

The experimental package contains two EXE files and 14 DLLs. The largest files are `libx265-217.dll` (21.61 MiB) and `avcodec-63.dll` (16.41 MiB). The total includes all imported third-party DLLs, including the MinGW UCRT64 dependencies and the AV1 decoder. The custom build saves **280.18 MiB (65.3% of the full Release build)** before adding licenses and notices. [x265 package file list](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-x265)

## FFmpeg components used by the app

| Scenario | FFmpeg components |
| --- | --- |
| Opening a clip | `ffprobe.exe` returns JSON. The app reads the duration, whether the clip contains audio, dimensions, frame rate, bitrate, sample aspect ratio, rotation, and flags for attached pictures or thumbnails. [Clip opening code](../lib/src/media/video_engine.dart#L183) · [FFprobe JSON documentation](https://ffmpeg.org/ffprobe.html#json) |
| Gallery covers and timeline frames | Video decoding, precise seeking, the `scale`, `setsar`, and `pad` filters, the `mjpeg` encoder, the `image2pipe` muxer, and the `file` and `pipe` protocols. [FFmpeg command](../lib/src/media/video_engine.dart#L336) · [Timeline filter](../lib/src/media/video_engine.dart#L764) |
| Exporting | `libx265` with `-preset slow`, CRF mode, and two-pass mode with shared statistics. The first audio track, when present, uses `aac`. The filters are `scale`, `setsar`, `pad`, and `fps`. The first pass uses the `null` muxer. The final output uses `mp4` with `hvc1` and `+faststart`. File access and progress reporting use `file` and `pipe`. [Export command](../lib/src/media/video_engine.dart#L498) · [libx265 options](https://ffmpeg.org/ffmpeg-codecs.html#libx265) |
| Playback | Media Kit loads its own `libmpv-2.dll` (28.39 MiB in this Release build). The app calls the media player through `Player`. An inspection of the DLL export table with `dumpbin` showed the `mpv_*` API. The FFmpeg utilities require the `libav*` APIs and need their own shared DLLs. [Dependencies](../pubspec.yaml#L20) · [Editor code](../lib/src/editor/editor.dart#L75) |

The app looks for both command-line tools in `ffmpeg/bin/` or `ffmpeg/`. The package can omit `ffplay.exe`. The app passes `-preset slow` directly to the x265 library, so the package can also omit the `presets/` and `doc/` directories. [Binary discovery](../lib/src/media/video_engine.dart#L164) · [libx265 implementation](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavcodec/libx265.c#L255-L281) · [FFmpeg preset files](https://ffmpeg.org/ffmpeg.html#Preset-files)

## Packaging options

1. **Install a subset of the current Gyan 9.1 package.** In `windows/CMakeLists.txt`, install `bin/ffmpeg.exe` and `bin/ffprobe.exe` to `ffmpeg/bin`, and `LICENSE` and `README.txt` to `ffmpeg/`. When updating an existing Release build, remove leftover files from the previous layout in the directory managed by the installer. This ensures that incremental builds also benefit from the size reduction. The package uses the same binary version, codecs, and command-line arguments. [Current installation rule](../windows/CMakeLists.txt#L88) · [CMake install documentation](https://cmake.org/cmake/help/latest/command/install.html)
2. **Build FFmpeg with shared DLLs.** Build both utilities for Windows x64 from a pinned source revision. With `--enable-shared --disable-static`, the two command-line tools can share one set of `av*.dll`, `sw*.dll`, and common dependencies. Install the DLLs they import alongside the utilities in `ffmpeg/bin`. Build a static variant with the same components and measure both complete packages. Compare the total file size and the size of the compressed Release archive. Pin the version, build configuration, and SHA-256 of the finished archive in CI. [Current release source revision](https://github.com/FFmpeg/FFmpeg/commit/74e4393595) · [Configure options](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure#L90-L177) · [Building for Windows](https://ffmpeg.org/platform.html#Windows)

## Custom build configuration

Start with FFmpeg's built-in demuxers, decoders, parsers, and bitstream filters. Restrict the encoders to `libx265,aac,mjpeg`, the output formats to `mp4,null,image2pipe`, and the protocols to `file,pipe`. Disable `ffplay`, documentation, capture and output devices, network support, and hardware acceleration autodetection. Include `aresample` for automatic audio format negotiation with the encoder and `premultiply_dynamic` for alpha format negotiation. The `configure` script adds common CLI filters, including autorotation filters, and includes MP4 dependencies through `mov_muxer`. [FFmpeg 9.1 dependency graph](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure#L3750-L4225) · [Automatic conversions in libavfilter](https://ffmpeg.org/ffmpeg-filters.html#Filtergraph-syntax) · [Alpha format negotiation](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavfilter/formats.c#L360-L431)

The file picker and gallery accept MP4/M4V/MOV, MKV/WebM, AVI, WMV, MPEG/MPG, MTS/M2TS/TS, and FLV. Their main demuxers are `mov`, `matroska`, `avi`, `asf`, `mpegps`, `mpegts`, and `flv`. Passing a file path as a command-line argument also accepts other extensions. Files with the same extension can contain different codecs. MP4 and MKV can contain H.264, HEVC, or AV1. AVI can contain MPEG-4 Part 2 or MJPEG. `ffprobe` can use parsers and decoders to determine stream properties from headers and packets. Verify both metadata and frame extraction. [Supported extensions](../lib/src/gallery/gameplay_recording_library.dart#L6) · [Command-line argument](../lib/src/app/pam_punk_studio_app.dart#L37) · [FFmpeg demuxers](https://ffmpeg.org/ffmpeg-formats.html#Demuxers) · [Input stream analysis in FFmpeg 9.1](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavformat/demux.c#L2480-L2525)

For AV1 software decoding, keep `libaom-av1` from the current distribution or test `libdav1d`. NVIDIA Highlights can record in AV1, and the built-in `av1` decoder in FFmpeg 9.1 requires hardware acceleration. The current distribution used its default decoder to extract a frame from an AV1 MP4 sample. Forcing the built-in `av1` decoder without hardware acceleration produced an error. [AV1 recording in NVIDIA Highlights](https://www.nvidia.com/en-gb/geforce/release-notes/NVAPP/10_0_1/Web/nvapp-v10_0_1-web-release-highlights/) · [AV1 decoder in FFmpeg 9.1](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavcodec/av1dec.c#L665-L676)

When disabling external library autodetection, include `zlib` and `bzlib` explicitly if Matroska files with compressed tracks need support. Narrow the list of input components after testing a representative set of recordings and agreeing on the supported formats. [Matroska decompression](https://github.com/FFmpeg/FFmpeg/blob/n9.1/libavformat/matroskadec.c#L1600-L1650)

Build with `--enable-gpl --enable-libx265` to keep the current export behavior. The `configure` script locates the x265 headers and library through `pkg-config`. MSYS2 UCRT64 provides both a DLL and a static x265 archive. As a separate experiment, build x265 with `HIGH_BIT_DEPTH=OFF` and `ENABLE_CLI=OFF` because the editor always sends 8-bit `yuv420p` to the encoder. Test 10-bit source decoding separately. Keep the optimized SIMD implementations and measure the effect of `--enable-small` on package size and speed. Changing HEVC encoders requires verifying CRF mode, two-pass mode, and the 20,000,000-byte limit again. [Configure check for x265](https://github.com/FFmpeg/FFmpeg/blob/n9.1/configure#L7106-L7107) · [x265 package for MSYS2 UCRT64](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-x265) · [x265 settings](https://github.com/Multicorewareinc/x265/blob/master/source/CMakeLists.txt#L716-L735) · [Export format](../lib/src/media/video_engine.dart#L546)

## Verification performed

Two temporary builds, one with the two Gyan utilities and one with the experimental DLLs, passed the same `VideoEngine` checks on 15 synthetic clips. Both builds passed utility discovery, metadata reads, JPEG extraction for timeline frames and gallery covers, 15 CRF exports, and 15 two-pass exports. The tests checked duration, dimensions, audio presence, progress for each pass, and HEVC with the `hvc1` tag. Exports from the build with shared DLLs ranged from 4,455 to 80,750 bytes. The tests ran through Dart on a local Windows machine with `PATH` restricted to Windows system directories. Release verification still needs a real NVIDIA Highlights recording, a UI launch, export performance measurements, and testing on a clean Windows installation. [VideoEngine implementation](../lib/src/media/video_engine.dart#L121)

The sample set included MP4 with AV1/AAC, MP4 with 10-bit AV1, MP4 with H.264/AAC and a Cyrillic filename, MOV with H.264/AAC and 90° rotation, WebM with VP9 and no audio, MKV with 10-bit HEVC/Opus, AVI with MPEG-4 Part 2/MP3, FLV with MP3, MPG with MPEG-2/MP2, TS with H.264/AAC, WMV2/WMA, H.264 with a 5:4 sample aspect ratio, H.264 with an attached cover image, ProRes 4444 with an alpha channel, and a variable-frame-rate clip.

In the experimental build, `-encoders` listed three encoders (`aac`, `libx265`, and `mjpeg`), and `-protocols` listed two protocols (`file` and `pipe`). The export log for 10-bit AV1 confirmed software decoding through `libdav1d` and HEVC encoding through `libx265`.

The experimental build used FFmpeg 9.1 in MSYS2 UCRT64. The package versions were GCC 16.2.0-7, NASM 3.02-1, x265 4.3-1, dav1d 1.5.5-1, zlib 1.4-2, bzip2 1.0.8-4, and xz 5.8.5-1. The SHA-256 of the `ffmpeg-9.1.tar.xz` source archive is `1A4D394AE63D190A526CD052EB4415C156B5C5E2DF37EFAB41A7DE0B8FDE2433`. Run these commands from a separate directory next to the extracted source tree. [FFmpeg 9.1 source archive](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz) · [Building in MSYS2](https://ffmpeg.org/platform.html#Native-Windows-compilation-using-MSYS2)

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

Install `ffmpeg.exe` and `ffprobe.exe` in `ffmpeg/bin` alongside the DLLs identified in the verified import dependency tree.

- FFmpeg DLLs include `avcodec-63.dll`, `avfilter-12.dll`, `avformat-63.dll`, `avutil-61.dll`, `swresample-7.dll`, and `swscale-10.dll`.
- External codec and compression DLLs include `libx265-217.dll`, `libdav1d-7.dll`, `libbz2-1.dll`, `liblzma-5.dll`, and `libz-1.dll`.
- MinGW runtime DLLs include `libgcc_s_seh-1.dll`, `libstdc++-6.dll`, and `libwinpthread-1.dll`.

## Verification before replacing the binaries

- Open current NVIDIA Highlights and OBS recordings, generate their covers and timeline frames, and export them. The minimum comparison set includes H.264/AAC, HEVC/AAC, AV1 with software decoding, WebM with VP9/Opus, MOV with PCM audio or rotation, and one sample each for AVI, WMV, MPEG-PS, MPEG-TS, and FLV. Include a clip without audio, a clip with a nonstandard sample aspect ratio, a clip with attached cover art, a variable-frame-rate clip, and a path containing spaces or Cyrillic characters. [Stream and parameter selection](../lib/src/media/video_engine.dart#L210)
- Check CRF export, both passes using shared x265 statistics, automatic retry when the size limit is exceeded, and cancellation. Verify the `hvc1` tag, trimmed duration, preserved audio, progress reporting, and a file size below 20,000,000 bytes. [Export and progress handling](../lib/src/media/video_engine.dart#L416)
- Install the experimental archive on a clean Windows x64 machine without MSYS2 or a system-wide FFmpeg installation. Verify both tools in `ffmpeg/bin`, all DLLs, and playback through Media Kit. Use the same measurement method for the unpacked Release build and the final archive. Measure export times for the same clips. [Moving the Release build](../README.md#L21) · [Building FFmpeg for Windows](https://ffmpeg.org/platform.html#Windows)

## Distribution

Gyan lists GPLv3 for the current Essentials distribution. The custom build with `libx265` enables GPL support, and `--enable-version3` keeps the current distribution's GPLv3 licensing choice. When publishing binaries, include the licenses and notices and make the corresponding source for FFmpeg, x265, and the included components available alongside the release, including patches and build scripts. The licenses for the distributed components define the scope of the corresponding source. FFmpeg's license documentation states that builds using `--enable-nonfree` cannot be redistributed. [Gyan build terms](https://www.gyan.dev/ffmpeg/builds/#about-these-builds) · [FFmpeg 9.1 license](https://github.com/FFmpeg/FFmpeg/blob/74e4393595/LICENSE.md) · [x265 license](https://github.com/Multicorewareinc/x265/blob/master/COPYING) · [GNU GPLv3, Section 6](https://gcc.gnu.org/onlinedocs/libstdc++/manual/manual/appendix_gpl.html)
