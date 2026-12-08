# Pam Punk Studio

A clip editor for Windows. Drag a video into the window, set the trim points on the timeline, and click **Export clip**. Press Space to play or pause the selection and Ctrl+O to open a file.

Pam Punk Studio uses a dark theme with violet, cyan, and lime accents. Use **Open video** in the gallery or press Ctrl+O from the editor. The arrow beside the clip title returns to the gallery. UI text is stored in `lib/l10n/app_en.arb`.

H.265 is the default export codec. H.264 is also available. Both profiles save an MP4 in `%USERPROFILE%\Videos\Pam Punk Studio`, fit the image into 1280×720 while preserving its aspect ratio, and export at 60 fps. Use **Exported videos** in the title bar to open that folder in File Explorer. The file must be smaller than 10,000,000 bytes. In the export sheet, the crystal and progress meter respond to FFmpeg, with the current pass, estimated percentage, speed, and any retries shown alongside them. Reduced motion keeps the effect still between progress updates. Click **Cancel** during encoding. When encoding finishes, the same sheet shows the video player and **Show in File Explorer**.

## Build

You need Flutter with Windows support and Visual Studio with the Desktop development with C++ workload. The first build downloads the native video player libraries and the [FFmpeg 9.1 Essentials distribution for Windows x64](https://github.com/GyanD/codexffmpeg/releases/tag/9.1).

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

Run the executable from `build\windows\x64\runner\Release`. Keep the accompanying DLLs and the `data` and `ffmpeg` folders beside it when moving or sharing the build. The app automatically uses the bundled `ffmpeg.exe` and `ffprobe.exe` from `ffmpeg\bin`.

## NVIDIA Highlights

- The NVIDIA Highlights gallery fills the workspace until you open a clip. It automatically scans `%LOCALAPPDATA%\Temp\Highlights` or `%TEMP%\Highlights`. If NVIDIA saves clips elsewhere, choose a folder in the gallery. The selected folder applies until you close the app.
- Covers use the frame at 20 seconds or a frame near the end of a shorter clip. Pam Punk Studio preserves the frame's aspect ratio and stores JPGs up to 480 pixels tall in the `highlights-thumbnails` folder beside the executable.
