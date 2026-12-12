# Pam Punk Studio

**Your local gameplay gallery for Windows.** Browse recordings from NVIDIA, OBS Studio and Xbox Game Bar in one place. Rate and tag your favorites, then trim a highlight and export it as an MP4 to share. Your recordings stay in their original folders.

[Download for Windows x64](https://github.com/dealnotedev/pam_punk_studio/releases/latest) · [Build from source](#build)

![Pam Punk Studio showing six Hunt: Showdown clips from two folders with a rating and a custom tag](docs/images/gallery.png)

## Find the moment

Download `Release.zip` from the latest release, extract it to a writable folder and run `pam_punk_studio.exe`. The gallery looks for your recording folders at startup. Choose **Add clips folder** to include another folder and keep it in the gallery across launches.

- **Preview a recording.** Hover over a thumbnail and drag the seek bar to skip ahead. Gallery previews start muted and have their own volume control.
- **Mark a favorite.** Open a clip, give it a score from 1 to 10 and add tags like `comeback` or `duo`. Expand **Rated clips** to sort by rating, date or name across folders.
- **Reconnect a moved clip.** In **Missing clips**, choose **Locate file** or **Find in…** to reconnect a recording with its saved rating and tags.

## Share a highlight

Open a recording and use **Set start** and **Set end** to keep the part you want. Press **Space** to play or pause the selection. For a still image, pause on a frame and choose **Copy frame**.

![The editor with seven seconds selected on the timeline and the MP4 export settings visible](docs/images/editor.png)

Choose **Export clip** to save a separate MP4 under 20 MB. Open **Export folder** to find the file in `%USERPROFILE%\Videos\Pam Punk Studio`, then attach it to a message or upload it to a service that accepts H.265 video. Pam Punk Studio processes the video on your PC and leaves the original untouched.

*The screenshots show selected frames from Hunt: Showdown recordings. Folder paths are anonymized.*

<details>
<summary>Keyboard controls</summary>

| Action | Shortcut |
| --- | --- |
| Open a video | Ctrl+O |
| Play or pause the selection | Space |
| Focus a timeline marker | Tab |
| Move the focused marker by one frame | Left or Right |
| Apply or cancel an edit to Start, Playhead or End | Enter or Esc |

You can also drag a video into the window or choose **Open video**.

</details>

<details>
<summary>What stays on your PC</summary>

The gallery lists folders with recordings, newest first, and skips the export folder. Click the video count to open a folder in File Explorer.

Pam Punk Studio stores ratings and tags in `%LOCALAPPDATA%\Pam Punk Studio\catalog.sqlite`. It caches JPEG thumbnails up to 480 pixels tall in `highlights-thumbnails` beside the executable. The default thumbnail comes from the 20-second mark or near the end of a shorter recording.

</details>

<details>
<summary>Export modes and file size</summary>

The switch beside **Export clip** remembers your choice.

- **Fast** uses NVIDIA NVENC, Intel Quick Sync or AMD AMF. A short test at startup checks for a working GPU encoder. If none passes, the panel explains why. If hardware encoding fails during export, Pam Punk Studio switches to x265.
- **Quality** uses the x265 `slow` preset on the CPU. At 0.15 bits per pixel or higher it uses CRF with a bitrate ceiling. Tighter budgets use two passes with a fast first pass. Size retries repeat only the second pass.

Both modes can use GPU decoding for compatible footage, including 4K AV1. Exports use H.265 (HEVC Main) in MP4. The encoder preserves the aspect ratio, selects a 720p or 1080p cap and keeps the source frame rate up to 60 fps. It rounds recorder averages such as 59.9998 fps to a standard rate.

The app normally budgets 19 MB for video, audio and container overhead. It checks the file size before saving and retries if the result reaches 20,000,000 bytes. The progress dialog shows the current pass, speed and retries. Choose **Cancel** to stop, or play the finished export in the dialog.

</details>

## Build

Install Flutter with Windows support and Visual Studio with the **Desktop development with C++** workload. The first Windows x64 build downloads the native video player libraries and builds the project's FFmpeg 9.1 profile with a temporary MSYS2 toolchain. Allow 3 GB of temporary disk space. Subsequent builds reuse the cached runtime.

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

Run the executable from `build\windows\x64\runner\Release`. Keep the DLLs and the `data` and `ffmpeg` folders beside it. The app uses the bundled `ffmpeg.exe` and `ffprobe.exe` from `ffmpeg\bin`. The build replaces the installed `ffmpeg` folder, including runtime DLLs and license notices.

See the [FFmpeg build notes](https://github.com/dealnotedev/pam_punk_studio/blob/master/docs/ffmpeg-build-research.md) for runtime features and distribution requirements. To package the app with its updater, follow the [Windows release guide](https://github.com/dealnotedev/pam_punk_studio/blob/master/docs/windows-releases.md).
