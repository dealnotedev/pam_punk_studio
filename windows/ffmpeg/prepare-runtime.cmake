cmake_minimum_required(VERSION 3.14)

if(NOT DEFINED FFMPEG_CACHE_DIR OR NOT IS_ABSOLUTE "${FFMPEG_CACHE_DIR}")
  message(FATAL_ERROR "FFMPEG_CACHE_DIR must be an absolute build directory")
endif()

file(MAKE_DIRECTORY "${FFMPEG_CACHE_DIR}")
file(LOCK "${FFMPEG_CACHE_DIR}/build.lock" GUARD PROCESS TIMEOUT 900)

set(runtime "${FFMPEG_CACHE_DIR}/runtime")
set(cache_manifest "${FFMPEG_CACHE_DIR}/runtime-files.txt")
file(SHA256 "${CMAKE_CURRENT_LIST_FILE}" prepare_hash)
file(SHA256 "${CMAKE_CURRENT_LIST_DIR}/build-runtime.sh" build_hash)
file(SHA256 "${CMAKE_CURRENT_LIST_DIR}/stage-runtime.sh" stage_hash)
file(SHA256 "${CMAKE_CURRENT_LIST_DIR}/vf_pamfx.c" filter_hash)
file(SHA256 "${CMAKE_CURRENT_LIST_DIR}/vf_pamloop.c" loop_hash)
foreach(source vf_pamrife.c pam_rife.h rife/prepare.cmake rife/CMakeLists.txt
               rife/pam_rife.cpp rife/model.rc.in rife/warp.comp)
  file(SHA256 "${CMAKE_CURRENT_LIST_DIR}/${source}" source_hash)
  string(APPEND rife_hash "${source_hash}")
endforeach()
if(NOT FFMPEG_TOOLCHAIN_ONLY)
  file(SHA256 "${CMAKE_CURRENT_LIST_DIR}/pam_preview.c" preview_hash)
  file(SHA256 "${CMAKE_CURRENT_LIST_DIR}/pam_surface.h" surface_hash)
endif()
string(SHA256 input_hash "${prepare_hash}${build_hash}${stage_hash}${filter_hash}${loop_hash}${preview_hash}${surface_hash}${rife_hash}")

if(EXISTS "${cache_manifest}")
  file(STRINGS "${cache_manifest}" cached_files)
  if(cached_files)
    list(GET cached_files 0 cached_hash)
    list(REMOVE_AT cached_files 0)
    set(cache_complete TRUE)
    foreach(file IN LISTS cached_files)
      if(NOT EXISTS "${runtime}/${file}")
        set(cache_complete FALSE)
      endif()
    endforeach()
    if(cache_complete AND cached_hash STREQUAL input_hash
        AND EXISTS "${runtime}/bin/ffmpeg.exe"
        AND EXISTS "${runtime}/bin/ffprobe.exe"
        AND EXISTS "${runtime}/bin/pam_preview.dll"
        AND EXISTS "${runtime}/bin/pam_rife.dll")
      return()
    endif()
  endif()
endif()

set(work "${FFMPEG_CACHE_DIR}/work")
set(work_hash "")
if(EXISTS "${work}/inputs.sha256")
  file(READ "${work}/inputs.sha256" work_hash)
endif()
# Keep a partially built toolchain when only the local filter has changed.
if(NOT work_hash STREQUAL prepare_hash)
  file(REMOVE_RECURSE "${work}")
endif()
file(MAKE_DIRECTORY "${work}")
file(WRITE "${work}/inputs.sha256" "${prepare_hash}")

function(run log)
  execute_process(COMMAND ${ARGN} WORKING_DIRECTORY "${work}"
    RESULT_VARIABLE result OUTPUT_FILE "${work}/${log}" ERROR_FILE "${work}/${log}")
  if(NOT result STREQUAL "0")
    message(FATAL_ERROR "FFmpeg build step failed (${result}). See ${work}/${log}")
  endif()
endfunction()

function(unpack url name sha256)
  if(EXISTS "${work}/${name}.unpacked")
    return()
  endif()
  set(archive "${work}/${name}")
  if(EXISTS "${archive}")
    file(SHA256 "${archive}" archive_hash)
  endif()
  if(NOT "${archive_hash}" STREQUAL "${sha256}")
    file(DOWNLOAD "${url}" "${archive}" TLS_VERIFY ON
      EXPECTED_HASH "SHA256=${sha256}" TIMEOUT 180)
  endif()
  run("extract-${name}.log" tar.exe -xf "${archive}" -C "${work}")
  file(WRITE "${work}/${name}.unpacked" "")
endfunction()

message(STATUS "Preparing the Pam Punk Studio FFmpeg runtime")
unpack("https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz" "ffmpeg-9.1.tar.xz"
  "1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433")
unpack("https://codeload.github.com/FFmpeg/nv-codec-headers/tar.gz/refs/tags/n13.1.15.0"
  "nv-codec-headers-n13.1.15.0.tar.gz"
  "2255bc74d038b95aa4be30f5f66322c2176acbdb90ada1851db6993536fbeaf7")
unpack("https://repo.msys2.org/distrib/x86_64/msys2-base-x86_64-20261120.tar.xz"
  "msys2-base-x86_64-20261120.tar.xz"
  "bd267f65e3656706d5e3b27d4f7d6c498e8ee3a54fcc3be200b7079bfc01f74a")

set(ENV{MSYSTEM} "UCRT64")
set(ENV{CHERE_INVOKING} "1")
set(ENV{MSYS2_PATH_TYPE} "minimal")
set(bash "${work}/msys64/usr/bin/bash.exe")
set(ffmpeg_source "${work}/ffmpeg-9.1")
set(nvidia_source "${work}/nv-codec-headers-n13.1.15.0")

if(NOT EXISTS "${work}/toolchain-ready")
  run("keyring.log" "${bash}" --login -c [=[
    set -e
    trap 'gpgconf --kill all' EXIT
    pacman-key --init
    pacman-key --populate msys2
    pacman -Sy --needed --noconfirm msys2-keyring
  ]=])
  # A core upgrade can close its shell. Start a new shell for the full upgrade.
  run("core-update.log" "${bash}" --login -c "pacman -Syu --noconfirm")
  run("full-update.log" "${bash}" --login -c "pacman -Syu --noconfirm")
  run("toolchain.log" "${bash}" --login -c [=[
    set -e
    trap 'gpgconf --kill all' EXIT
    pacman -S --needed --noconfirm make \
      mingw-w64-ucrt-x86_64-{gcc,clang,nasm,pkgconf,x265,dav1d,lame,zlib,bzip2,xz,libvpl,amf-headers}
    make -C "$(cygpath -au -- "$1")" PREFIX=/ucrt64 install
  ]=] prepare-toolchain "${nvidia_source}")
  file(WRITE "${work}/toolchain-ready" "")
endif()

if(FFMPEG_TOOLCHAIN_ONLY)
  return()
endif()

set(candidate "${work}/runtime")
file(REMOVE_RECURSE "${candidate}")
include("${CMAKE_CURRENT_LIST_DIR}/rife/prepare.cmake")
run("compile.log" "${bash}" --login "${CMAKE_CURRENT_LIST_DIR}/build-runtime.sh"
  "${ffmpeg_source}" "${work}/objects" "${work}/install")
run("stage.log" "${bash}" --login "${CMAKE_CURRENT_LIST_DIR}/stage-runtime.sh"
  "${work}/install" "${candidate}" "${ffmpeg_source}")

file(GLOB_RECURSE files RELATIVE "${candidate}" "${candidate}/*")
file(REMOVE_RECURSE "${runtime}")
file(RENAME "${candidate}" "${runtime}")
string(REPLACE ";" "\n" inventory "${files}")
file(WRITE "${cache_manifest}" "${input_hash}\n${inventory}\n")
file(REMOVE_RECURSE "${work}")
