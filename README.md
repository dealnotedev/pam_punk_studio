# Pam Punk Studio

**Pam Punk Studio is a gameplay clip editor and recording gallery for Windows.** Find a play across your NVIDIA, OBS Studio and Xbox Game Bar folders. Trim it frame by frame, slow down the action and time a caption or sound to the replay.

Your edits save on your PC and your recordings stay in their original folders. [Send a clip to your phone](#send-to-phone) with a QR code, export an **MP4 under 20 MB** for Discord or send a **TikTok draft**.

[Download for Windows x64](https://github.com/dealnotedev/pam_punk_studio/releases/latest/download/Release.zip) · [Website](https://dealnotedev.github.io/pam_punk_studio/) · [Quick start](https://dealnotedev.github.io/pam_punk_studio/guide/) · [Build from source](#build)

## Light and dark themes

![The same six clips in Pam Punk Studio, with the light theme on the left and the dark theme on the right](docs/images/gallery-split.png)

The gallery and editor have two themes, **Light** and **Dark**. The default **System** setting follows Windows. Use the button beside the window controls to cycle through **System → Light → Dark**. Pam Punk Studio remembers your choice.

[Compare the themes interactively](https://dealnotedev.github.io/pam_punk_studio/#themes) · [Light screenshot](docs/images/gallery-light.png) · [Dark screenshot](docs/images/gallery-dark.png)

*The screenshots use frames from Hunt: Showdown recordings with sample filenames, ratings and tags.*

## Make your first clip

1. Extract the entire `Release.zip` into its own empty, writable folder and run `pam_punk_studio.exe`. Keep personal files elsewhere because the updater replaces files in this folder.
2. [Find a recording](#find-the-moment) in the gallery, drag it into the window or press **Ctrl+O**. Set the start and end of the highlight and [choose a crop](#crop-the-video).
3. For a quick cut, go straight to [Export](#share-a-highlight). For a replay, choose **Edit video → + Add layer → Fun Presets → Time → Instant Replay**. Adjust the timing of the zoom, sliding caption and sound together or [edit each layer](#edit-video-in-the-current-window).
4. Choose **Done** to return from the layer editor. Open **Export** to [send the clip to your phone](#send-to-phone), save a local MP4 for Discord or [share to TikTok](#post-to-tiktok). Reopen the recording later to [continue editing](#save-and-reopen-an-edit).

Upgrading from 1.5.x? Close the app and back up `%LOCALAPPDATA%\Pam Punk Studio` first if you might roll back. Older versions cannot open the upgraded catalog. [Release notes](https://github.com/dealnotedev/pam_punk_studio/releases/latest) · [Installation and updates](docs/windows-releases.md)

## Find the moment

The gallery looks for your recording folders at startup. Choose **Add clips folder** to include another folder and keep it in the gallery across launches.

- **Preview a recording.** Hover over a thumbnail and drag the seek bar to skip ahead. Gallery previews start muted and have their own volume control.
- **Mark a favorite.** Open a clip, give it a score from 1 to 10 and add tags like `comeback` or `duo`. Expand **Rated clips** to sort by rating, date or name across folders.
- **Find clips by tag.** Click a tag on a thumbnail or press **Ctrl+F** and choose a tag from the suggestions. Each matching clip appears once, newest first. Click the filter title to edit your selection. Choose **Match all** to require every selected tag or **Match any** to include clips with at least one. In a narrow panel, change this setting beside the clip count and open the tag picker for **Clear all**.
- **Find clips without tags.** Choose **Untagged** at the top of **Search tags**. Adding a tag removes the clip from these results and keeps it open in the editor.
- **Reconnect a moved clip.** For a rated or tagged recording, open **Missing clips** and choose **Locate file** or **Find in…** to reconnect its project, rating and tags. If both recordings already have edits, the editor keeps them separate.

## Share a highlight

Open a recording and use **Set start** and **Set end** to keep the part you want. Press **Space** on the editor background to play or pause the selection. With a button focused, **Space** activates that button. For a still image, pause on a frame and choose **Copy frame**.

To remove the recording’s audio, click the speaker beside the crop controls or beside the source time in **Edit video**. This mutes the original audio in the editor and in every export profile. Added sounds still play. If there are no audible sounds in the selection, the MP4 has no audio track. The volume control over the picture only affects preview playback.

Choose **Export** above the preview. If you’re editing layers, choose **Done** in the title bar first. The panel shows the source range and **Edited length** including speed changes, freezes and repeats. Press **Esc** to dismiss it.

With **Discord · 20 MB**, the panel updates the planned resolution and frame rate as you trim. Choose **Fast** for hardware encoding or **Quality** for CPU encoding, then **Export clip**. Watch the preview fill in as the video encodes. Play the finished MP4 or choose **Show in File Explorer** to attach it to a message. The default export folder is `%USERPROFILE%\Videos\Pam Punk Studio`.

### Send to Phone

Choose **Export → Send to Phone**. Review the resolution and frame rate, then choose **Export and send**. Studio saves the MP4 locally, checks its size and displays a private QR code. No account or mobile app is required.

1. Connect both devices to the internet. The phone can use Wi-Fi or mobile data. Studio tries a direct connection first. If necessary, a relay forwards the encrypted clip without storing it. Mobile data charges may apply.
2. Scan within two minutes and tap **Receive clip**. Keep the code off shared screens. Anyone who claims the invitation first can receive your clip.
3. Keep the page open until Studio shows **Received on phone**. The browser has verified the file. On iPhone, choose **Share → Save Video** to save it in Photos. On Android, choose **Download** and look in Downloads or your gallery. Studio suggests the same filename as the MP4 on your PC. Your phone may rename it when saving.

If the direct transfer stops, choose **Try again** and scan the new code to use the relay. If Studio cannot confirm receipt, check the phone before sending again.

The phone profile encodes HEVC with optional AAC up to 1080p and 60 fps, with a 48 MiB limit. Longer edits can reduce the bitrate, resolution or frame rate. Check that your phone and target app can play HEVC. To resend the same file, choose **Send again** or close the QR dialog and use **Send to Phone** beside **Show in File Explorer**. The latter also works for a finished Discord export.

### Crop the video

In either editor, hover over the four frame icons near the trim controls to see their names. Click **Square · 1:1**, **Landscape · 16:9** or **Portrait · 9:16** to apply that crop immediately. **Original** restores the full frame.

To reposition a crop, click its highlighted icon again. Drag left or right when the source is wider than the selected ratio, or up or down when it is taller. The frame snaps to the center along that axis and stays centered on the other. Matching ratios keep the frame centered in both directions. Click the same icon again to keep the new position. Press **Esc** to cancel.

For precise placement, click inside the frame. Use the arrow keys to move one pixel, **Shift** plus an arrow to move ten or **Home** to center it. The preview, **Copy frame** and all export profiles share the crop. Reopening the recording restores the saved trim and crop even if you removed every layer. Switching recordings discards an unconfirmed crop adjustment.

### Edit video in the current window

Choose **Edit video** above the timeline or click the layer count beside it. The gallery and export panel make room for a larger preview, floating tools and a timeline with one row per layer.

![The layer editor with a gameplay preview, floating sticker library and timed layers below the filmstrip](docs/images/editor-layers.png)

| Add layer | What you can do |
| --- | --- |
| [Text](#add-text-to-the-video) | Animate captions with separate entrance and exit motions. |
| [Stickers](#add-stickers-pictures-and-gifs) | Pick from 37 animated designs or import pictures, GIFs and WebP animations. |
| [Effects](#add-video-effects) | Combine 19 effects, including zooms, camera shake and glitches. |
| [Speed & Time](#change-video-speed-and-time) | Slow down a play, ramp the speed, freeze a frame or repeat the action. |
| [Sound FX](#add-sound-fx) | Mix 43 sounds or import your own. Lower the game audio while a cue plays. |
| [Fun Presets](#insert-or-save-a-fun-preset) | Start with 34 editable reactions or save your own for another recording. |

- **Add a layer.** Position the playhead and click **+ Add layer** above the filmstrip, or **+** in a narrow window. **Text** starts a new caption immediately. For the other tools, click a tile to insert it. Drag the title bar of a library or its settings to uncover the video.
- **Edit an existing layer.** Click the layer name, icon or timing bar to select it. Click the **Edit layer** pencil to open its settings. Click the empty track to seek. Drag the middle of the bar to move it or either edge to adjust its duration. The start and end times follow the pointer. Text and stickers are numbered from the back of the stack, starting at **#1**.
- **Zoom in on an edit.** Choose **Fit selection** beside the filmstrip to see the selected interval with a little context. In a narrow window, use **Timeline zoom**. Over the filmstrip, use **Ctrl+wheel** to zoom around the pointer and **Shift+wheel** to pan. You can also drag the time labels above the strip to pan. **Show full recording** restores the original view. Zooming and panning leave the edit and undo history intact.
- **Adjust timing.** Click **Precise trim** at the right end of the toolbar to set the start, playhead and end times or reset the selection. Focus a time field to see any additional digits down to microseconds. The time beside the filmstrip always follows the source recording.
- **Check the selection.** The shaded portions of layer bars fall outside the export. Hover over a warning to see whether the selection cuts off part or all of a layer. The simple timeline and export panel count fully excluded layers. Widening the selection brings them back.
- **Make room.** Scroll through the layers below the fixed video strip. Drag the divider above the timeline to resize it, or double-click the divider to reset its height.
- **Finish editing.** Use **Undo** and **Redo** above the filmstrip to review changes. Choose **Done** in the window title bar to return to the clip, then **Export** when you’re ready. **Esc** closes the active tool first. With no tool open, **Esc** finishes editing.

### Group layers

1. Check the boxes beside two or more ungrouped layers, such as a caption, a sticker and a sound. Checking a box leaves the active layer selected. Choose **Group** above the timeline, enter a name and click **Create group**.
2. Drag the group’s bar to move the layers together while preserving their relative timing. Use the arrow beside the group name to collapse or expand its rows. You can still move a collapsed group.
3. Click the group name, its icon or a member and choose **Group → Edit group** to set **Group start** precisely, preview the group or open a member’s settings. The **Group** menu also offers **Rename group**, **Ungroup** and **Remove group**. Ungrouping keeps the individual layers. Removing the group deletes them together.

### Add text to the video

1. Pause where the words should appear. Choose **+ → Text** and type over the selected sample. A new layer lasts up to two seconds inside the trim. Repeat to add another layer, or duplicate the current one.
2. Choose **Style** for Studio, Meme, Clean, Neon or Comic. Customize the font, alignment, fill, outline, background and shadow. Drag the words on the paused video. The left handle changes line wrapping, the corner changes font size and the upper handle rotates the layer. **Position** includes opacity and a reset button.
3. Drag the center of the text strip below the video timeline to move the layer. Drag either edge or edit **Text start** and **Text end** for exact timing on the edited timeline. Trimming through an animation keeps its original timing.
4. In **Motion**, pick **Fade**, **Slide**, **Pop**, **Bounce**, **Shake** or **Spin** independently for **In** and **Out**. Set the duration and choose **Preview animation** to play just that layer's time range. For overlapping text and stickers, select a layer on the timeline and use **Bring forward** or **Send backward** to change which layer is on top.
5. Check the placement in the preview. Layers follow the selected crop. Choose **Done**, then **Export**. Visible text is included in **Copy frame** and burned into the exported MP4. The original recording stays unchanged.

### Add stickers, pictures and GIFs

- Choose **+ → Stickers** to browse 37 animated designs. Hover over a tab icon to see its name or a sticker to preview its loop.
- Select the diamond tab, **Specials**, to find **Facepalm**, **Rain Cat** and **Tongue Cat**. Hover over **Yes Cat** to see it nod or **No Cat** to see it shake its head.
- Scroll through **Studio** to find **1 HP** for a close call, **Key smash** for a frantic play or **This is fine** when everything goes wrong. Click a sticker to add it or its star to keep it in **Favorites**. **Recent** remembers the last 24 stickers used.
- Choose **Import** to add a PNG, JPEG, WebP or GIF. Find it again under **Imported**. Animated images keep their frame delays when you seek, trim or export.
- Turn off **Animate sticker** in the selected sticker's settings to show its first frame for the entire interval. This also works for animated GIF and WebP imports. Each copy has its own switch. **In** and **Out** motion still applies. Existing projects and saved presets keep their original playback.
- **Remove from library** hides an imported sticker from Imported, Recent and Favorites. The editor keeps its local copy for existing projects, presets and undo. Reimport the same file to list it again.
- Drag a sticker on the paused video, resize it from the corner or turn it with the top handle. **Position** includes horizontal and vertical flips and opacity. Use the same timing strip, layer order, motion presets and undo history as text.

Imports are limited to 16 MiB per file. Small animations work best. A sequence can contain up to 180 frames and 32 million decoded pixels across those frames. The editor keeps up to 64 million decoded pixels of imported artwork per open recording.

### Add video effects

1. Pause at the start of the action and choose **+ → Effects**. Browse **Camera**, **Glitch**, **Light** and **Fun**. Hover over a tile to watch it, then click to insert it at the playhead.
2. Drag the effect’s bar or its edges on the timeline, enter exact start and end times or choose a quick duration. Use the pencil on the effect’s row to reopen its settings.
3. Adjust **Intensity** and, for zoom, impact and fisheye effects, the focus point. Use **Preview effect** to play the interval. **Bypass effect** lets you compare the original while keeping that layer's settings.
4. Combine effects on the same interval. Text and stickers stay on top. The selected crop and effects carry through to **Copy frame** and **Export**. See [all 19 effects and performance measurements](docs/effects.md).

For HDR or wide-gamut recordings, remove visible text, stickers and effects before exporting, or use an SDR (BT.709) recording to keep those layers.

### Choose preview quality

Open **Preview quality** next to the speed control. **Auto** adapts to the player and available resources. **Performance**, **Balanced**, **High** and **Ultra** limit the longest side of the playback image. The button shows the selected preset, such as **1080p** for **High**. Choose **Original** for full resolution during playback, or pause to inspect a full-resolution frame. The setting applies to normal playback and Speed & Time and leaves export settings unchanged. If saving fails, the choice still applies for this session and you can retry. [See preview settings and Windows measurements](docs/preview-quality.md).

### Change video speed and time

The **0.25×–2×** controls above the video only change playback. To change the exported clip, add a **Speed & Time** layer. Time edits need separate intervals, but you can stack captions, effects and sounds over them.

1. Stop at the action and choose **+ → Speed & Time**. Choose **Slow Motion**, **Speed Up**, **Speed Ramp**, **Freeze Frame**, **Pause**, **Reverse**, **Replay**, **Boomerang** or **Stutter**.
2. Drag the cyan strip to move the edit. The ruler, filmstrip and layer bars show the result. Slowing down stretches the section, speeding up shortens it and repeated passes appear in playback order. For a ramp, drag either endpoint of the graph to change speed during playback.
3. Use **Preview edit** to play the section. Press **Space** to play the edited selection from the playhead. **Bypass time edit** excludes the edit from playback and export while keeping its settings.

To insert a **Pause**, drag its right edge or set **Hold**. A two-second pause adds two seconds to the clip. Click inside the striped section and choose **+** to add text, stickers, effects or sound. Drag the new layer's edges to choose when it appears. The video and original audio resume from the same point. **Freeze Frame** replaces the selected source interval with its first frame.

[Read about timing, audio and performance](docs/speed-and-time.md)

### Add Sound FX

- Choose **+ → Sound FX** to search 43 original sounds across six categories. Hover to listen and click to insert at the playhead. Choose **Import** to add an MP3 or WAV file up to 15 seconds and 16 MiB.
- To cover a word or phrase, choose **Comedy → Censor beep**. The beep starts at one second. Drag either edge on the timeline to shorten or extend it, or set **Sound start** and **Sound end**. With **Ducking** at its default 100%, the original recording drops out for the entire beep. Other sound layers keep playing.
- **Imported** shows how much of the 128-sound and five-minute limits you have used. Choose **Remove from library** on a sound to free its slot and duration. A local archive preserves playback in existing projects and presets. This action leaves the original file in place and does not reclaim disk space.
- Slide the sound on the timeline or drag its edges to trim it. In the inspector, drag the waveform to choose another part of the same recording. **Source in** and **Source out** allow precise adjustments without moving the insertion point.
- Set **Volume**, **Fade in** and **Fade out**. **Ducking** lowers the original soundtrack while the cue plays. A 70% setting leaves 30% of the original level. **Mute sound** keeps the layer for later. **Preview sound** plays its interval with the other layers.

### Insert or save a Fun Preset

1. Choose **+ → Fun Presets** and pick one of 34 reactions. **Studio** has 18 original reactions. **Time** has 16 more, including **Instant Replay**, **Wait for it** and **Directed by...**. The reaction plays on your video as soon as it is inserted.
2. The preset appears as a [group of layers](#group-layers). Drag its bar or edit **Group start** to move the entire reaction. Click a member’s pencil to adjust just that layer. Undoing the insertion removes every member together.
3. Choose **+ → Fun Presets → Create preset**, give it a name and select the layers to reuse. Find it under **Saved** on any clip. Removing a saved preset leaves earlier edits intact.

Near the end of a selection, review the proposed earlier start to keep the whole preset. If the entire selection is too short, the dialog lists each layer to shorten or omit. Cancel to leave the timeline unchanged. A time conflict shows the occupied interval so you can choose another position.

[Read about the sound mixer, presets and export](docs/sound-fx.md)

### Save and reopen an edit

Pam Punk Studio saves the trim, crop, original audio mute setting and layers in `%LOCALAPPDATA%\Pam Punk Studio\catalog.sqlite` 450 ms after your last edit. Reopen the same recording to continue, even if you opened it outside the gallery or never rated or tagged it. The editor matches the recording by path, size and modification time. If you move a rated or tagged recording, use **Missing clips** to reconnect it. The project, rating and tags move together. If any part fails, all three stay with the original entry.

- If loading fails, open **Project load error** above the timeline and choose **Retry**. You can cancel and leave the saved edits untouched.
- For a damaged project, **Start fresh** asks you to confirm **Delete saved edits**. This permanently deletes the trim, crop, original audio mute setting and layers for that recording. The original video stays intact.
- **Export without layers** lets you confirm the current trim and crop and save a local MP4 with the original soundtrack. The export excludes time edits, added sounds and all visual layers. It leaves the project untouched and cannot post to TikTok.
- If saving fails when you close the app, choose **Retry** or **Cancel** to keep editing. Unsaved edits stay in memory.
- If another window saved the same project, closing the app lets you **Discard conflicting edits** or **Cancel**. Discarding loses your unsaved changes to the affected clips and keeps the other window’s edits. The app saves changes to unrelated clips first.

<details>
<summary>Keyboard controls</summary>

| Action | Shortcut |
| --- | --- |
| Open a video | Ctrl+O |
| Search tags in the gallery | Ctrl+F |
| Move between suggestions, select a tag or close the list | Up or Down, Enter or Esc |
| Play or pause the selection | Space |
| Toggle bold or italic while typing a text layer | Ctrl+B or Ctrl+I |
| Undo a trim, crop, layer or group edit outside a text field | Ctrl+Z |
| Redo an edit outside a text field | Ctrl+Y or Ctrl+Shift+Z |
| Cancel a drag, close the active tool or finish editing | Esc |
| Move a focused group, layer or layer edge by one frame | Left or Right |
| Focus a timeline handle | Tab |
| Move the focused marker by one frame | Left or Right |
| Apply or cancel an edit to Start, Playhead or End | Enter or Esc |

You can also drag a video into the window or choose **Open video**.

</details>

<details>
<summary>What stays on your PC</summary>

The gallery lists folders with recordings, newest first, and skips the export folder. Click the video count to open a folder in File Explorer.

Pam Punk Studio stores ratings, tags and [edits](#save-and-reopen-an-edit) in `%LOCALAPPDATA%\Pam Punk Studio\catalog.sqlite`. The [catalog schema](lib/src/catalog/catalog_database.dart) is at version 6. Each [autosave](lib/src/editor/text/caption_store.dart) updates the project and replaces its layers in one SQLite transaction. If the write fails, the last saved edit stays intact. Undo history lasts only for the current editing session.

| Table | What it stores |
| --- | --- |
| `projects` | A stable project ID, recording path, size, modification time, trim, crop and last save time. Removing a clip from the catalog leaves its project intact. |
| `layers` | [One row per layer](lib/src/editor/text/layer_record.dart) with its project and layer IDs, order, type, start and end in source microseconds, and settings in `params_json`. |

Imported artwork and audio live in the adjacent `stickers` and `sounds` folders. Reimport the exact same file to reconnect missing media. [Saved Fun Presets](docs/sound-fx.md#fun-presets) live in `fun\library.json`.

The gallery caches JPEG thumbnails up to 480 pixels tall in `highlights-thumbnails` beside the executable. The default thumbnail comes from the 20-second mark or near the end of a shorter recording.

</details>

<details>
<summary>Export modes and file size</summary>

Pam Punk Studio remembers your export speed across profiles. For **Discord · 20 MB**, choose one of these modes.

- **Fast** uses NVIDIA NVENC, Intel Quick Sync or AMD AMF. A short test at startup checks for a working GPU encoder. If none passes, the panel explains why. If hardware encoding fails during export, Pam Punk Studio switches to x265.
- **Quality** uses the x265 `slow` preset on the CPU. At 0.15 bits per pixel or higher it uses CRF with a bitrate ceiling. Tighter budgets use two passes with a fast first pass. Size retries repeat only the second pass.

Both modes can use GPU decoding for compatible footage, including 4K AV1. Exports use H.265 (HEVC Main) in MP4 and preserve the aspect ratio selected in the editor. The Discord profile keeps up to 60 fps and lowers the resolution cap from 1080p to 720p as the bitrate budget tightens. If the budget is still too low, it reduces 60 fps to 30 fps or 59.94 fps to 29.97 fps. The export panel shows the planned resolution and frame rate as you trim. The editor rounds recorder averages such as 59.9998 fps to a standard rate. [Frame rate research](docs/discord-frame-rate-research.md)

The app normally budgets 19 MB for video, audio and container overhead. It checks the file size before saving and retries if the result reaches 20,000,000 bytes. The progress dialog shows the current pass, speed and retries. Choose **Cancel** to stop, or play the finished export in the dialog.

</details>

### Post to TikTok

Open **Export → TikTok** and choose **Connect TikTok**. Check the account shown in the editor. You can still edit clips and export locally with **Discord · 20 MB** without signing in.

Windows releases support [Direct Post](https://dealnotedev.github.io/pam_punk_studio/tiktok/) from 1.5.1 and [Draft](https://github.com/dealnotedev/pam_punk_studio/releases/tag/v1.6.0) from 1.6.0. If you connected before draft support, choose **Disconnect** and sign in again to grant upload access.

- **Draft** works with public and private accounts. Click **Send as Draft** to upload up to 10 minutes of video. Open the notification in your TikTok **Inbox** on your phone. Finish editing, add a caption, choose an audience and publish when ready. The desktop app sends no caption or post settings with a draft. [TikTok allows up to five pending drafts per account in any 24-hour period](https://developers.tiktok.com/docs/en/content-posting-api-get-started-upload-content).
- **Direct Post** publishes from Windows. While the Direct Post audit is pending, **Post to TikTok** requires a private TikTok account and **Only me** visibility. [TikTok limits direct posting](https://developers.tiktok.com/docs/en/content-sharing-guidelines) through the entire app to **five distinct accounts in any 24-hour period**.

To change the framing, [crop the video](#crop-the-video) on the timeline. Switching profiles keeps the same crop.

All aspect ratios support **Fast** hardware HEVC encoding and **Quality** CPU encoding with x265, the `slow` preset and CRF 14. If hardware encoding fails, the app retries in Quality with the same framing. TikTok exports support up to UHD at 60 fps with AAC at 256 kb/s when audio is present. Long clips get a lower bitrate ceiling to stay within the 4 GB upload limit. TikTok processes the uploaded file and controls playback quality.

Pam Punk Studio saves your session in Windows Credential Manager so you can reopen the app during the 24-hour session. If Windows cannot save the session, sign in again after restarting. Choose **Disconnect** to revoke access and remove the saved session.

Preview the selection in the editor. For **Direct Post**, enter an optional caption, choose an audience, set interactions and add any AI or brand disclosures. Third-party promotions require **Everyone** or **Friends** and are unavailable with **Only me**. Review the linked policies above **Post to TikTok**.

Both **Send as Draft** and **Post to TikTok** save the MP4 in your export folder and upload it directly to TikTok after conversion. Keep the app open during upload. You can close the progress window and reopen **Export → TikTok** to follow the transfer.

After TikTok confirms receipt, automatic status checks run for up to two minutes. If they pause or the upload is uncertain, choose **Check draft status** or **Check post status**. Choosing **Dismiss** or restarting the app clears local tracking without cancelling the upload. Check your TikTok **Inbox** for a draft or your profile for a direct post before sending the same clip again.

The service keeps encrypted account credentials for the session and processes captions and post settings only for **Direct Post**. See the [implementation and release checklist](docs/tiktok-direct-post.md) for testing and approval status.

## Build

Install Flutter with Windows support and Visual Studio with the **Desktop development with C++** workload. The first Windows x64 build compiles the project's FFmpeg 9.1 profile and native video decoder with a temporary MSYS2 toolchain. Allow 3 GB of temporary disk space. Subsequent builds reuse the cached runtime.

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

`flutter run`, `flutter build` and the [Windows packaging script](tools/build_release.ps1) enable **Send to Phone** and **TikTok** by default at `https://dealnote.dev`. Use `--dart-define=PAM_TRANSFER_ORIGIN=` to disable phone transfers or `--dart-define=PAM_TIKTOK_API=` to disable TikTok. For a Discord-only build, run `flutter build windows --release --dart-define=PAM_TIKTOK_API= --dart-define=PAM_TRANSFER_ORIGIN=`. See the [production service](backend/README.md#hosted-production) and [local Sandbox instructions](backend/README.md#local-sandbox-reference).

Run the executable from `build\windows\x64\runner\Release`. Keep the DLLs and the `data`, `ffmpeg` and `licenses` folders beside it. The gallery, editor and export window share [one player](lib/src/editor/source_player.dart). Its native decoder, `pam_preview.dll`, uses the same FFmpeg libraries as the bundled `ffmpeg.exe` and `ffprobe.exe` in `ffmpeg\bin`. The build replaces the installed `ffmpeg` folder, including runtime DLLs and license notices.

See the [FFmpeg build notes](https://github.com/dealnotedev/pam_punk_studio/blob/master/docs/ffmpeg-build-research.md) for runtime features and distribution requirements. To package the app with its updater, follow the [Windows release guide](https://github.com/dealnotedev/pam_punk_studio/blob/master/docs/windows-releases.md).
