# Lina Video Converter

A clip editor for Windows. Drag a video into the window, set the trim points on the timeline, and click **Convert**. Press Space to play or pause the selection and Ctrl+O to open a file.

The interface uses the Twitch Listener theme and components. The light and dark themes follow Windows settings. UI text is stored in `lib/l10n/app_en.arb`.

H.265 is the default export codec. H.264 is also available. Both profiles save an MP4 in `%USERPROFILE%\Videos\Lina`, fit the image into 1280×720 while preserving its aspect ratio, and export at 60 fps. The file must be smaller than 10,000,000 bytes. Progress shows the current FFmpeg pass, an approximate percentage, and retries if the output exceeds the limit.

## Build

You need Flutter with Windows support and Visual Studio with the Desktop development with C++ workload. The first build downloads the native video player libraries.

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

Export requires `ffmpeg.exe` and `ffprobe.exe`. Lina looks for both beside the executable and on PATH. You can also choose their folder in Settings for the current session. The FFmpeg build needs `libx265` for H.265 and `libx264` for H.264. Run the executable from `build\windows\x64\runner\Release` with the accompanying DLLs and `data` folder.

## Discord and NVIDIA Highlights

- Enable **Send via Discord in File Explorer** in Settings. In Windows 11, the command appears under **Show more options** for files Explorer recognizes as videos. If you move the build, enable the command again from its new location.
- The File Explorer command opens the clip in the editor. After **Convert for Discord**, Lina opens Discord and copies the exported MP4 to the clipboard. Choose a chat and press Ctrl+V. You can also use **Open folder** and drag the MP4 into the chat. Regular exports include an **Open Discord** button for the same action.
- The NVIDIA Highlights gallery fills the workspace until you open a clip. It automatically scans `%LOCALAPPDATA%\Temp\Highlights` or `%TEMP%\Highlights`. If NVIDIA saves clips elsewhere, choose a folder in the gallery. The selected folder applies until you close the app.
- Covers use the frame at 20 seconds or a frame near the end of a shorter clip. Lina preserves the frame's aspect ratio and stores JPGs up to 480 pixels tall in the `highlights-thumbnails` folder beside the executable.
