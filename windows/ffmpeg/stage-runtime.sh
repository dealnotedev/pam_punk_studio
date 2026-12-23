#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

[[ $# == 3 ]] || fail "Usage: bash $0 <make-install-prefix> <empty-runtime-output-dir> <ffmpeg-source-dir>"
[[ ${MSYSTEM:-} == UCRT64 ]] || fail 'Run this script in the MSYS2 UCRT64 environment.'

profile_bin=$(realpath -- "$1/bin")
runtime_dir=$(realpath -m -- "$2")
ffmpeg_source=$(realpath -- "$3")
recipe_dir=$(dirname -- "$(cygpath -au -- "$0")")
toolchain_bin=/ucrt64/bin
windows_dir=$(cygpath -u "${SYSTEMROOT:-${SystemRoot:-C:\Windows}}")
system_bin="$windows_dir/System32"

shopt -s dotglob nullglob
runtime_entries=("$runtime_dir"/*)
[[ ${#runtime_entries[@]} == 0 ]] || fail "Runtime output directory must be empty: $runtime_dir"
[[ -f "$ffmpeg_source/LICENSE.md" ]] || fail "Missing FFmpeg source license: $ffmpeg_source/LICENSE.md"

declare -A files=() package_owners=() external_packages=()
pending=(ffmpeg.exe ffprobe.exe pam_preview.dll pam_rife.dll)
package_owners[pam_rife.dll]='Pam Punk Studio (ncnn, glslang and RIFE 4.26)'
for name in "${pending[@]}"; do
    [[ -f "$profile_bin/$name" ]] || fail "Missing FFmpeg executable: $profile_bin/$name"
    files[$name]="$profile_bin/$name"
done

for ((index = 0; index < ${#pending[@]}; index++)); do
    name=${pending[index]}
    source=${files[$name]}
    # Skip the large exception and relocation tables in statically linked DLLs.
    headers=$(objdump -p "$source" | sed -n -E '/file format|Delay Import Directory|DLL Name:/p')
    [[ $headers == *'file format pei-x86-64'* ]] || fail "Expected a Windows x64 PE binary: $source"

    while IFS= read -r line; do
        if [[ $line =~ ^Entry\ d\ ([[:xdigit:]]+)[[:space:]]+[^[:space:]]+[[:space:]]+Delay\ Import\ Directory &&
            ! ${BASH_REMATCH[1]} =~ ^0+$ ]]; then
            fail "The delay-loaded DLLs in $source require separate import inspection."
        fi
        [[ $line =~ ^[[:space:]]*DLL\ Name:[[:space:]]*([^[:space:]]+) ]] || continue
        dependency=${BASH_REMATCH[1]}
        key=${dependency,,}
        [[ $key =~ ^[a-z0-9_.+-]+\.dll$ ]] || fail "Unexpected PE import '$dependency' in $source."
        [[ ! -v files[$key] ]] || continue

        if [[ -f "$profile_bin/$dependency" ]]; then
            files[$key]="$profile_bin/$dependency"
        elif [[ -f "$toolchain_bin/$dependency" ]]; then
            files[$key]="$toolchain_bin/$dependency"
            package=$(pacman -Qoq -- "${files[$key]}")
            package_owners[$key]=$package
            external_packages[$package]=1
        elif [[ $key == api-ms-win-* || $key == ext-ms-win-* || -f "$system_bin/$dependency" ]]; then
            continue
        else
            fail "Unresolved PE import '$dependency' in $source."
        fi
        pending+=("$key")
    done <<< "$headers"
done

mkdir -p -- "$runtime_dir/bin" "$runtime_dir/licenses/ffmpeg"
for name in "${pending[@]}"; do
    cp -- "${files[$name]}" "$runtime_dir/bin/$name"
done
cp -- "$ffmpeg_source/"COPYING.* "$ffmpeg_source/LICENSE.md" "$runtime_dir/licenses/ffmpeg/"
mkdir -p -- "$runtime_dir/licenses/ffmpeg/pamfx"
cp -- "$recipe_dir/"{vf_pamfx.c,vf_pamloop.c,vf_pamrife.c,pam_rife.h,pam_preview.c,pam_surface.h,build-runtime.sh,prepare-runtime.cmake,stage-runtime.sh} \
    "$runtime_dir/licenses/ffmpeg/pamfx/"
mkdir -p -- "$runtime_dir/licenses/ffmpeg/pamfx/rife"
cp -- "$recipe_dir/rife/"{CMakeLists.txt,prepare.cmake,pam_rife.cpp,model.rc.in,warp.comp} \
    "$runtime_dir/licenses/ffmpeg/pamfx/rife/"
cp -R -- "$profile_bin/../licenses/rife" "$runtime_dir/licenses/"

{
    printf '# Staged FFmpeg runtime\n\n'
    PATH="$system_bin" "$runtime_dir/bin/ffmpeg.exe" -version
    PATH="$system_bin" "$runtime_dir/bin/ffprobe.exe" -version
    printf '\n# Local modification by Pam Punk Studio\n'
    printf 'Sources for pam_preview.dll, pam_rife.dll, pamfx, pamloop, pamrife and rebuild scripts are in licenses/ffmpeg/pamfx/.\n'
    printf 'RIFE 4.26 from hzwer/Practical-RIFE, converted for ncnn by styler00dollar/VapourSynth-RIFE-ncnn-Vulkan (c3ec6aa). Uses ncnn 20261020 with glslang. See licenses/rife/ and rife/prepare.cmake in the recipes.\n'

    printf '\n# Staged files and MSYS2 package ownership\n'
    for name in "${pending[@]}"; do
        printf '%s\t%s\n' "$name" "${package_owners[$name]:-FFmpeg}"
    done

    printf '\n# MSYS2 packages supplying runtime DLLs\n'
    for package in "${!external_packages[@]}"; do
        pacman -Q -- "$package"
        pacman -Qi -- "$package" | sed -n -E '/^(URL|Licenses)[[:space:]]*:/p'
        installed_files=$(pacman -Qlq -- "$package")
        license_count=0
        while IFS= read -r license; do
            [[ $license == /ucrt64/share/licenses/* && -f $license ]] || continue
            mkdir -p -- "$runtime_dir/licenses/$package"
            cp -- "$license" "$runtime_dir/licenses/$package/"
            license_count=$((license_count + 1))
        done <<< "$installed_files"
        if ((license_count == 0)); then
            printf 'No license files installed in /ucrt64/share/licenses for this package.\n'
        fi
        printf '\n'
    done

    printf '# Exact versions of all installed MSYS2 packages\n'
    pacman -Q
} > "$runtime_dir/BUILD-MANIFEST.txt"

printf 'Staged %d Windows x64 runtime files in %s\n' "${#pending[@]}" "$runtime_dir"
