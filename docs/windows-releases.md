# Windows releases

## Send to Phone

Starting with 1.7.0, development and release builds use `https://dealnote.dev` by default. To disable Send to Phone in a custom build, run `flutter build windows --release --dart-define=PAM_TRANSFER_ORIGIN=`.

Test **Export → Send to Phone → Export and send** with a local HEVC/AAC clip. The first QR should appear after encoding succeeds. A Discord export should offer **Send to Phone** only as a manual action. Cancel the first invitation, resend from the completed preview and verify that the MP4 remains unchanged. Test Wi-Fi and mobile data separately. See the [phone instructions](../README.md#send-to-phone) and [TURN checks](../tools/phone_transfer/README.md#stage-j-production-turn).

## Stable releases

Run `./tools/build_release.ps1` from the repository root on Windows x64 with the Windows build prerequisites installed. Close any instances running from the project’s build output so Windows can replace the executables. The script builds Pam Punk Studio and its updater, then writes the archives and `SHA256SUMS.txt` to `build/releases/<version>-<timestamp>/`.

The packaging script and `flutter build windows` use the same [TikTok service](../lib/src/tiktok/client.dart) at `https://dealnote.dev`. People upgrading from builds that used the IP address need to sign in once on the new origin. Keep OAuth secrets and storage keys on the server. Run `flutter test --no-pub test/export_drawer_test.dart` to verify the TikTok panel without signing in or publishing a clip. Repeat with `--dart-define=PAM_TIKTOK_API= --dart-define=PAM_TRANSFER_ORIGIN=` to check the [build with local exports only](../README.md#build).

- `Release.zip` is the full Windows x64 distribution. Extract it into a dedicated, writable Pam Punk Studio folder and run `pam_punk_studio.exe` from there. Use this archive for first-time installations, upgrades from builds without the updater, and updates to the updater itself.
- `update.zip` contains the current app build. The updater checks the download against the size and SHA-256 digest from GitHub before applying it.

Set `version` in both `pubspec.yaml` and `updater/pubspec.yaml` to the next `major.minor.patch+build` value and publish a stable GitHub release with the corresponding `v<major>.<minor>.<patch>` tag. A build version of `0.1.1+2` uses the tag `v0.1.1`. Attach `Release.zip`, `update.zip`, and `SHA256SUMS.txt` to the release. [GitHub releases](https://github.com/dealnotedev/pam_punk_studio/releases)

Both archives include the [Pion and WebRTC dependency notices](../packages/pam_punk_webrtc/THIRD_PARTY_NOTICES.md) at `licenses/pam_punk_webrtc/THIRD_PARTY_NOTICES.md`. Packaging checks this file against the source and checks both executable versions before writing the archives.

Updates replace the contents of the installation folder with the paths in `update.zip` and preserve the `updater` and `highlights-thumbnails` folders. Keep personal files outside the installation folder. The clip editor saves its exports to `%USERPROFILE%\Videos\Pam Punk Studio` by default.

The updater records the top-level names from the verified ZIP. It ignores unrelated top-level entries that appear in staging and stops before replacing files if an expected entry is missing. Existing top-level names that cannot be safely moved on Windows stay in place. The same names in the ZIP still block extraction.

If an older updater reports a path outside the installation area, close Studio and the updater. Extract the full `Release.zip` into a new, empty, writable folder outside any synced folders. Run `pam_punk_studio.exe` there and keep the old folder until you verify the new installation. An in-app update preserves the installed updater, so it cannot deliver an updater fix.

If an update is interrupted, run `updater\pam_punk_studio_updater.exe` from the installation folder to recover it.

The [packaging script](../tools/build_release.ps1) reads the current CMake install manifest. Both archives include `ffmpeg/bin/ffmpeg.exe`, `ffmpeg/bin/ffprobe.exe`, `ffmpeg/bin/pam_preview.dll`, `ffmpeg/bin/pam_rife.dll`, their shared libraries, `ffmpeg/BUILD-MANIFEST.txt` and `ffmpeg/licenses/`. See the [FFmpeg build notes](ffmpeg-build-research.md) for distribution requirements.

For the first release with the shared preview decoder, check that both archives omit the former video plugins, `libmpv-2.dll`, its notices and the plugin's ANGLE libraries. The [updater](../updater/lib/core/installation.dart) removes those files when it replaces the old installation. For a manual upgrade, extract `Release.zip` into an empty folder to avoid keeping old DLLs. Test gallery playback, editing with audio and playback of a finished export from the extracted folder.
