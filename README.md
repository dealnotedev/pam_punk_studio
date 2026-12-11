# Pam Punk Studio

A clip editor for Windows. Drag a video into the window, set the trim points on the timeline, and click **Export clip**. Press Space to play or pause the selection and Ctrl+O to open a file.

Focus a timeline marker with Tab and use the Left or Right arrow key to step by one frame. For a specific timestamp, edit **Start**, **Playhead**, or **End** below the timeline. Press Enter to apply the time or Esc to cancel the edit.

Pam Punk Studio uses a dark theme with violet, cyan, and lime accents. Use **Open video** in the gallery or press Ctrl+O from the editor. The arrow beside the clip title returns to the gallery. UI text is stored in `lib/l10n/app_en.arb`.

Exports encode H.265 (HEVC Main) in MP4 and stay below 20,000,000 bytes. The editor picks a 720p or 1080p resolution cap to match the source and bitrate budget. It preserves the aspect ratio and keeps the original frame rate up to 60 fps, rounding recorder averages such as 59.9998 fps to a standard rate. Export normally budgets 19 MB for video, audio, and container overhead. The app checks the actual file size before saving and retries oversized exports automatically.

The switch next to **Export clip** chooses the encoder, and the app remembers the choice:

- **Fast** encodes on the GPU with NVIDIA NVENC, Intel Quick Sync, or AMD AMF. At startup the app runs a short test encode to find a working encoder. On NVIDIA cards, decoding, scaling, and encoding all stay on the GPU. GPU exports take seconds. Long clips lose a little detail compared with Quality. If the GPU encoder fails during an export, the export continues with x265 and the dialog says so. **Fast** is unavailable when no encoder passes the test, for example with an NVIDIA driver older than 610, and the panel shows the reason.
- **Quality** uses the x265 `slow` preset. Budgets of at least 0.15 bits per pixel use CRF with a bitrate ceiling. Tighter budgets use two-pass encoding with a fast first pass. Retries for an oversized file repeat only the second pass.

Both modes read source frames with the GPU decoder when one is available. GPU decoding is faster for 4K AV1 recordings, and it can read NVIDIA recordings that the software AV1 decoder rejects.

Use **Export folder** beside the window controls to open `%USERPROFILE%\Videos\Pam Punk Studio`. During export, the crystal and progress meter respond to FFmpeg, and the dialog shows the current settings, pass, estimated percentage, speed, and retries. Reduced motion keeps the effect still between progress updates. Click **Cancel** to stop encoding. The finished export can be played in the dialog or shown in File Explorer.

## Build

You need Flutter with Windows support and Visual Studio with the Desktop development with C++ workload. The first Windows x64 build downloads the native video player libraries and builds the project's FFmpeg 9.1 profile using a temporary MSYS2 toolchain. Allow extra time and 3 GB of temporary disk space for the first build. Subsequent builds use the cached runtime.

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

Run the executable from `build\windows\x64\runner\Release`. Keep the accompanying DLLs and the `data` and `ffmpeg` folders beside it when moving or sharing the build. The app automatically uses the bundled `ffmpeg.exe` and `ffprobe.exe` from `ffmpeg\bin`.

The `ffmpeg` folder contains the two tools, their runtime DLLs, and build and license notices. The build replaces this folder on installation so previous FFmpeg files are removed. See the [FFmpeg build notes](docs/ffmpeg-build-research.md) for the selected features and source requirements for distribution.

To distribute the app with its updater, follow the [Windows release guide](docs/windows-releases.md).

## Gameplay recordings

- The gallery finds recording folders at startup and shows them together after scanning. It reads the configured NVIDIA and OBS Studio folders, the Windows Xbox Game Bar folder, and supported default locations. Each section shows its folder path and video count. Click the count to open the folder in File Explorer.
- The gallery skips the app's export folder and shows only folders with recordings. The newest recordings appear first within each section, and the newest recording in each section determines its position. Use **Add clips folder** to save another folder in the gallery across launches.
- Hover over a clip in the main gallery to preview it. Gallery audio is muted by default. Use the speaker button and volume slider on the preview to control gallery audio independently of the editor. Use the seek bar just below the preview to jump ahead or back.
- Covers use the frame at 20 seconds or a frame near the end of a shorter clip. Pam Punk Studio preserves the frame's aspect ratio and stores JPGs up to 480 pixels tall in the `highlights-thumbnails` folder beside the executable.
