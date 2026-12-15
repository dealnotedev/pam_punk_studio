# Windows releases

Run `./tools/build_release.ps1` from the repository root on Windows x64 with the Windows build prerequisites installed. Close any instances running from the project’s build output so Windows can replace the executables. The script builds Pam Punk Studio and its updater, then writes the archives and `SHA256SUMS.txt` to `build/releases/<version>-<timestamp>/`.

The packaging script uses the same [Production HTTPS origin](../lib/src/tiktok/client.dart) as `flutter build windows`. The editor enables TikTok by default. Keep OAuth secrets and storage keys on the server. Run `flutter test --no-pub test/export_drawer_test.dart` to verify the TikTok panel without signing in or publishing a clip. Repeat with `--dart-define=PAM_TIKTOK_API=` to check the [Discord-only build](../README.md#build).

- `Release.zip` is the full Windows x64 distribution. Extract it into a dedicated, writable Pam Punk Studio folder and run `pam_punk_studio.exe` from there. Use this archive for first-time installations, upgrades from builds without the updater, and updates to the updater itself.
- `update.zip` contains the current app build. The updater checks the download against the size and SHA-256 digest from GitHub before applying it.

Set `version` in `pubspec.yaml` to the next `major.minor.patch+build` value and publish a stable GitHub release with the corresponding `v<major>.<minor>.<patch>` tag. A build version of `0.1.1+2` uses the tag `v0.1.1`. Attach `Release.zip`, `update.zip`, and `SHA256SUMS.txt` to the release. [GitHub releases](https://github.com/dealnotedev/pam_punk_studio/releases)

Updates replace the contents of the installation folder with the paths in `update.zip` and preserve the `updater` and `highlights-thumbnails` folders. Keep personal files outside the installation folder. The clip editor saves its exports to `%USERPROFILE%\Videos\Pam Punk Studio` by default.

If an update is interrupted, run `updater\pam_punk_studio_updater.exe` from the installation folder to recover it.

The [packaging script](../tools/build_release.ps1) reads the current CMake install manifest. Both archives include `ffmpeg/bin/ffmpeg.exe`, `ffmpeg/bin/ffprobe.exe`, `ffmpeg/bin/pam_preview.dll`, their shared libraries, `ffmpeg/BUILD-MANIFEST.txt` and `ffmpeg/licenses/`. See the [FFmpeg build notes](ffmpeg-build-research.md) for distribution requirements.

For the first release with the shared preview decoder, check that both archives omit the former video plugins, `libmpv-2.dll`, its notices and the plugin's ANGLE libraries. The [updater](../updater/lib/core/installation.dart) removes those files when it replaces the old installation. For a manual upgrade, extract `Release.zip` into an empty folder to avoid keeping old DLLs. Test gallery playback, editing with audio and playback of a finished export from the extracted folder.
