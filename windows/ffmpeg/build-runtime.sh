#!/usr/bin/env bash
set -euo pipefail

if (( $# != 3 )); then
  printf 'Usage: %s <ffmpeg-source-dir> <build-dir> <install-prefix>\n' "$0" >&2
  exit 2
fi

source_dir=$(cygpath -au -- "$1")
build_dir=$(cygpath -au -- "$2")
install_prefix=$(cygpath -au -- "$3")
recipe_dir=$(dirname -- "$(cygpath -au -- "$0")")

if [[ ! -f "$source_dir/configure" ]]; then
  printf 'FFmpeg configure script not found in %s\n' "$source_dir" >&2
  exit 2
fi

mkdir -p -- "$build_dir"
cd -- "$build_dir"

# Configure recognizes ./src without expanding its path. Keep all paths passed
# to FFmpeg's build scripts relative so the checkout can contain spaces.
mkdir -p src
cp -a -- "$source_dir/." src/

# Register the local filter in the private FFmpeg 9.1 source copy. Each run
# starts from the original Makefile and registry, including after a retry.
cp -- "$recipe_dir/vf_pamfx.c" src/libavfilter/
cp -- "$recipe_dir/vf_pamloop.c" src/libavfilter/
cp -- "$recipe_dir/vf_pamrife.c" "$recipe_dir/pam_rife.h" src/libavfilter/
sed -i '/^extern const FFFilter ff_vf_pad;$/a extern const FFFilter ff_vf_pamrife;' src/libavfilter/allfilters.c
printf '\nOBJS-$(CONFIG_PAMRIFE_FILTER) += vf_pamrife.o\n' >> src/libavfilter/Makefile
sed -i '/^extern const FFFilter ff_vf_pad;$/a extern const FFFilter ff_vf_pamloop;' src/libavfilter/allfilters.c
printf '\nOBJS-$(CONFIG_PAMLOOP_FILTER) += vf_pamloop.o\n' >> src/libavfilter/Makefile
sed -i '/^extern const FFFilter ff_vf_pad;$/a extern const FFFilter ff_vf_pamfx;' src/libavfilter/allfilters.c
printf '\nOBJS-$(CONFIG_PAMFX_FILTER) += vf_pamfx.o\n' >> src/libavfilter/Makefile

# The hardware probes use lavfi. The decoder probe uses the null muxer's
# default video encoder, wrapped_avframe.
# Clang compiles the CUDA filters with FFmpeg's compatibility headers.
TMPDIR=. sh ./src/configure \
  --prefix=/ffmpeg-runtime \
  --enable-shared --disable-static --disable-autodetect \
  --enable-gpl --enable-version3 --enable-libx265 --enable-libdav1d --enable-libmp3lame \
  --enable-zlib --enable-bzlib --enable-lzma \
  --enable-ffnvcodec --enable-nvenc --enable-nvdec --enable-d3d11va \
  --enable-cuda-llvm --nvcc=clang \
  --enable-libvpl --enable-amf \
  --disable-ffplay --disable-doc --disable-debug --disable-network \
  --disable-devices --enable-indev=lavfi \
  --disable-encoders \
  --enable-encoder=libx265,aac,mjpeg,wrapped_avframe,hevc_nvenc,hevc_qsv,hevc_amf,pcm_s16le,libmp3lame \
  --disable-muxers --enable-muxer=mp4,mp3,wav,null,image2pipe,pcm_s16le \
  --disable-protocols --enable-protocol=file,pipe \
  --disable-filters \
  --enable-filter=split,concat,reverse,areverse,asetrate,tpad,settb,pamloop,pamrife \
  --enable-filter=scale,setsar,pad,fps,aresample,premultiply_dynamic,setpts,scale_cuda,pad_cuda,testsrc2,nullsrc,overlay,pamfx \
  --enable-filter=amix,amultiply,aformat,asetpts,apad,alimiter,atempo,volume,adelay,afade,anull,asplit,pan

for feature in \
  FFMPEG FFPROBE SHARED AVDEVICE CUDA NVDEC NVENC D3D11VA LIBVPL AMF \
  LAVFI_INDEV LIBDAV1D_DECODER WRAPPED_AVFRAME_DECODER \
  LIBX265_ENCODER AAC_ENCODER MJPEG_ENCODER WRAPPED_AVFRAME_ENCODER \
  HEVC_NVENC_ENCODER HEVC_QSV_ENCODER HEVC_AMF_ENCODER \
  H264_NVDEC_HWACCEL HEVC_NVDEC_HWACCEL AV1_NVDEC_HWACCEL \
  H264_D3D11VA2_HWACCEL HEVC_D3D11VA2_HWACCEL AV1_D3D11VA2_HWACCEL \
  MP4_MUXER NULL_MUXER IMAGE2PIPE_MUXER FILE_PROTOCOL PIPE_PROTOCOL \
  SCALE_FILTER SETSAR_FILTER PAD_FILTER FPS_FILTER ARESAMPLE_FILTER \
  PREMULTIPLY_DYNAMIC_FILTER SETPTS_FILTER SCALE_CUDA_FILTER PAD_CUDA_FILTER \
  TESTSRC2_FILTER NULLSRC_FILTER TRIM_FILTER ATRIM_FILTER TRANSPOSE_FILTER \
  OVERLAY_FILTER PNG_DECODER IMAGE2PIPE_DEMUXER PAMFX_FILTER PAMRIFE_FILTER \
  SPLIT_FILTER CONCAT_FILTER REVERSE_FILTER AREVERSE_FILTER ASETRATE_FILTER TPAD_FILTER SETTB_FILTER PAMLOOP_FILTER \
  PCM_S16LE_ENCODER PCM_S16LE_MUXER PCM_S16LE_DEMUXER PCM_S16LE_DECODER \
  LIBMP3LAME_ENCODER MP3_MUXER WAV_MUXER \
  AMIX_FILTER AMULTIPLY_FILTER AFORMAT_FILTER ASETPTS_FILTER APAD_FILTER ALIMITER_FILTER ATEMPO_FILTER
do
  if ! grep -Fqx "#define CONFIG_${feature} 1" config.h config_components.h; then
    printf 'FFmpeg configure did not enable %s. See ffbuild/config.log.\n' "$feature" >&2
    exit 1
  fi
done

make -j "${JOBS:-$(nproc)}"
make install DESTDIR=stage
mkdir -p -- "$install_prefix"
cp -a -- stage/ffmpeg-runtime/. "$install_prefix/"

# The editor loads this small decoder alongside the exact FFmpeg libraries
# used by its export tools. Use the staged public headers and import libraries.
gcc -std=c11 -O3 -Wall -Wextra -shared -s \
  -I"$install_prefix/include" -L"$install_prefix/lib" \
  -o "$install_prefix/bin/pam_preview.dll" "$recipe_dir/pam_preview.c" \
  -lavformat -lavcodec -lswscale -lavutil -ld3d11 -ldxgi -ldxguid
