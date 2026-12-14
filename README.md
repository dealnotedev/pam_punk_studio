# Pam Punk Studio

**Your local gameplay gallery for Windows.** Browse recordings from NVIDIA, OBS Studio and Xbox Game Bar in one place. Rate and tag your favorites, then trim a highlight and export it as an MP4 to share. Your recordings stay in their original folders.

[Download for Windows x64](https://github.com/dealnotedev/pam_punk_studio/releases/latest) · [Build from source](#build)

![Pam Punk Studio showing six Hunt: Showdown clips from two folders with a rating and a custom tag](docs/images/gallery.png)

## Find the moment

Download `Release.zip` from the latest release, extract it to a writable folder and run `pam_punk_studio.exe`. The gallery looks for your recording folders at startup. Choose **Add clips folder** to include another folder and keep it in the gallery across launches.

- **Preview a recording.** Hover over a thumbnail and drag the seek bar to skip ahead. Gallery previews start muted and have their own volume control.
- **Mark a favorite.** Open a clip, give it a score from 1 to 10 and add tags like `comeback` or `duo`. Expand **Rated clips** to sort by rating, date or name across folders.
- **Find clips by tag.** Click a tag on a thumbnail or press **Ctrl+F** and choose a tag from the suggestions. Each matching clip appears once, newest first. Click the filter title to edit your selection. Choose **Match all** to require every selected tag or **Match any** to include clips with at least one. In a narrow panel, change this setting beside the clip count and open the tag picker for **Clear all**.
- **Find clips without tags.** Choose **Untagged** at the top of **Search tags**. Adding a tag removes the clip from these results and keeps it open in the editor.
- **Reconnect a moved clip.** In **Missing clips**, choose **Locate file** or **Find in…** to reconnect a recording with its saved rating and tags.

The theme button next to the window controls cycles through system, light and dark modes. Pam Punk Studio follows Windows by default and remembers your choice.

## Share a highlight

Open a recording and use **Set start** and **Set end** to keep the part you want. Press **Space** to play or pause the selection. For a still image, pause on a frame and choose **Copy frame**.

![The editor with seven seconds selected on the timeline and the MP4 export settings visible](docs/images/editor.png)

Choose **Export** in the editor’s top toolbar to open the panel on the right. The button stays hidden until you close the panel with **×**. The **Discord · 20 MB** profile shows the planned resolution, frame rate and encoding settings as you change the selection. Choose **Fast** or **Quality**, then **Export clip** to save a separate MP4 under 20 MB. Use **Show in File Explorer** to locate the file and attach it to a message. Pam Punk Studio processes the video on your PC and leaves the original untouched.

*The screenshots show selected frames from Hunt: Showdown recordings. Folder paths are anonymized.*

<details>
<summary>Keyboard controls</summary>

| Action | Shortcut |
| --- | --- |
| Open a video | Ctrl+O |
| Search tags in the gallery | Ctrl+F |
| Move between suggestions, select a tag or close the list | Up or Down, Enter or Esc |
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

Pam Punk Studio remembers your export speed across profiles. For **Discord · 20 MB**, choose one of these modes.

- **Fast** uses NVIDIA NVENC, Intel Quick Sync or AMD AMF. A short test at startup checks for a working GPU encoder. If none passes, the panel explains why. If hardware encoding fails during export, Pam Punk Studio switches to x265.
- **Quality** uses the x265 `slow` preset on the CPU. At 0.15 bits per pixel or higher it uses CRF with a bitrate ceiling. Tighter budgets use two passes with a fast first pass. Size retries repeat only the second pass.

Both modes can use GPU decoding for compatible footage, including 4K AV1. Exports use H.265 (HEVC Main) in MP4 and preserve the aspect ratio. The Discord profile keeps up to 60 fps and lowers the resolution cap from 1080p to 720p as the bitrate budget tightens. If the budget is still too low, it reduces 60 fps to 30 fps or 59.94 fps to 29.97 fps. The export panel shows the planned resolution and frame rate as you trim. The editor rounds recorder averages such as 59.9998 fps to a standard rate. [Frame rate research](docs/discord-frame-rate-research.md)

The app normally budgets 19 MB for video, audio and container overhead. It checks the file size before saving and retries if the result reaches 20,000,000 bytes. The progress dialog shows the current pass, speed and retries. Choose **Cancel** to stop, or play the finished export in the dialog.

</details>

### Post to TikTok

Starting with version 1.5.1, open **Export → TikTok** in the Windows editor. Choose **Connect TikTok** and sign in with a **private TikTok account**. You can still edit clips and export locally with **Discord · 20 MB** without signing in.

While the Direct Post audit is pending, choose **Only me** for each post. [TikTok limits](https://developers.tiktok.com/docs/en/content-sharing-guidelines) posting through the entire app to **five distinct accounts in any 24-hour period**. If the limit is reached, try again later. [See the step-by-step guide](https://dealnotedev.github.io/pam_punk_studio/tiktok/).

Under **Video format**, choose **Original** to keep the full frame, **1:1** for a centered square or **9:16** for a centered vertical crop. The editor previews the selected area as you trim. Switching profiles retains your format for the current editor session. Discord always uses the full frame.

All three formats support **Fast** hardware HEVC encoding and **Quality** CPU encoding with x265, the `slow` preset and CRF 14. If hardware encoding fails, the app retries in Quality with the same framing. TikTok exports support up to UHD at 60 fps with AAC at 256 kb/s when audio is present. Long clips get a lower bitrate ceiling to stay within the 4 GB upload limit. TikTok processes the uploaded file and controls playback quality.

Check the connected account in the editor. Pam Punk Studio saves your session in Windows Credential Manager so you can reopen the app during the 24-hour session. If Windows cannot save the session, sign in again after restarting. Choose **Disconnect** to revoke access and remove the saved session.

Preview the selection in the editor. In the export panel, enter an optional caption, choose an audience, set interactions and add any AI or brand disclosures. Third-party promotions require **Everyone** or **Friends** and are unavailable with **Only me**. Review the linked policies above **Post to TikTok**.

Choose **Post to TikTok** once to save the MP4 in your export folder and automatically upload it to TikTok after conversion. Keep the app open during upload. You can close the progress window and reopen **Export → TikTok** to follow the transfer.

After TikTok confirms receipt, automatic status checks run for up to two minutes. If checks pause or the upload is uncertain, choose **Check post status** for a single check. Choosing **Dismiss** or restarting the app clears local tracking without cancelling the post. Check your TikTok profile before posting the same clip again.

The service processes your caption and settings and keeps encrypted account credentials for the session. The video travels directly from your PC to TikTok. See the [implementation and release checklist](docs/tiktok-direct-post.md) for testing and approval status.

## Build

Install Flutter with Windows support and Visual Studio with the **Desktop development with C++** workload. The first Windows x64 build downloads the native video player libraries and builds the project's FFmpeg 9.1 profile with a temporary MSYS2 toolchain. Allow 3 GB of temporary disk space. Subsequent builds reuse the cached runtime.

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

These direct Flutter commands build the editor with local export only. The [Windows packaging script](tools/build_release.ps1) enables TikTok using the public HTTPS origin of the [Production service](backend/README.md#hosted-production).

Run the executable from `build\windows\x64\runner\Release`. Keep the DLLs and the `data` and `ffmpeg` folders beside it. The app uses the bundled `ffmpeg.exe` and `ffprobe.exe` from `ffmpeg\bin`. The build replaces the installed `ffmpeg` folder, including runtime DLLs and license notices.

See the [FFmpeg build notes](https://github.com/dealnotedev/pam_punk_studio/blob/master/docs/ffmpeg-build-research.md) for runtime features and distribution requirements. To package the app with its updater, follow the [Windows release guide](https://github.com/dealnotedev/pam_punk_studio/blob/master/docs/windows-releases.md).
