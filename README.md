# Pam Punk Studio

**Pam Punk Studio is a gameplay clip editor and recording gallery for Windows.** Find a play across your NVIDIA, OBS Studio and Xbox Game Bar folders. Trim it frame by frame, slow down the action and time a caption or sound to the replay.

Your edits save on your PC and your recordings stay in their original folders. [Send a clip to your phone](#send-to-phone) with a QR code, export an **MP4 under your Discord upload limit**, send a draft or [post directly to TikTok](#post-to-tiktok).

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
4. Choose **Done** to return from the layer editor. Open **Export** to [save the audio](#export-audio-only), [send the clip to your phone](#send-to-phone), save a local MP4 for Discord or [share to TikTok](#post-to-tiktok). Reopen the recording later to [continue editing](#save-and-reopen-an-edit).

If you might roll back, close the app and back up `%LOCALAPPDATA%\Pam Punk Studio` before upgrading. Older versions cannot open the upgraded catalog. [Release notes](https://github.com/dealnotedev/pam_punk_studio/releases/latest) · [Installation and updates](docs/windows-releases.md)

## Find the moment

The gallery looks for your recording folders at startup. In wide windows, opening a video replaces the sidebar with your current gallery at the same width. In narrow windows, the library menu shows icons and counts, and videos open across the full window. Use the back arrow to return to the same section, filters and scroll position.

- **All recordings** groups clips from all your folders by file creation date, newest first. A **NEW** badge before the title marks recordings you haven't viewed or have marked as new.
- **New recordings** groups new files by creation date. When the editor shows the first frame or you choose **Mark as viewed**, the badge disappears. The clip stays in the list until you leave **New recordings** and select it again. Hover previews and editing tags from the gallery keep the badge.
- **Right-click a recording** in the gallery or beside the editor. You can also focus the card and press **Shift+F10** or the Menu key. Choose **Edit tags…**, **Mark as viewed** or **Mark as new** without switching the open video. **Open** loads the recording in Studio. **Open in default player** plays the original file in your Windows video app.
- **Manage the file.** The same menu offers **Show in File Explorer**, **Copy path**, **Properties** and **Move to Recycle Bin**. These file actions also work in **Exports**.
- **Move a recording.** Drag its card onto another folder in the list that appears. The recording keeps its saved details. The confirmation message offers **Undo**.
- **Rated** lets you sort scored clips by rating, date or name. Open a clip to give it a score from 1 to 10 and add tags like `comeback` or `duo`.
- **Sessions** groups recordings of the same game with gaps of up to 30 minutes. When the game is unknown, Studio groups by folder.
- **Projects** lists available videos with at least one added layer, most recently edited first. A single title counts, even when hidden. Trimming and cropping don't add layers. Exporting keeps the project in the list and preserves its edit date.
- **Exports** lists MP4, MP3 and WAV files in your export folder. Click a row to watch a video in Studio or open an audio file in your default player. Press **Esc** to return to the list. You can also show the file in File Explorer or [send an eligible video to your phone](#send-to-phone).
- **Sources** lists recording folders. Choose **Add clips folder** to keep a folder here even when it's empty. The storage bar shows usage and free space on the drive where Studio saves exports.
- **Preview a recording.** Hover over a thumbnail in the gallery or beside the open video. Drag the seek bar to skip ahead. Gallery previews start muted and have their own volume control.
- **Find clips by tag.** Click a tag on a thumbnail or press **Ctrl+F** and choose a tag. **Search** opens across the whole library, whichever section you started in. Click the filter title to edit your selection. Choose **Match all** to require every selected tag or **Match any** to include clips with at least one.
- **Find clips without tags.** Choose **Untagged** at the top of **Search tags**. Adding a tag removes the clip from these results and keeps it open in the editor.
- **Reconnect a moved clip.** In **All recordings**, **Missing clips** lists missing videos with saved layers, a rating or tags. Choose **Locate file** or **Find in…** to reconnect a video. If the found file already has saved data, the app combines the tags, keeps the higher rating and preserves all projects. The most recently edited project opens automatically.
- **Select missing clips.** Check individual clips or click the empty checkbox in the **Missing clips** header to select all. A dash means some clips are selected. A check mark means all are selected. Click either to clear the selection. With focus in the section, Ctrl+A selects all clips and Esc clears the selection.
- **Reconnect several clips.** Choose **Find in…** in the header to search a folder and its subfolders once. The app reconnects unique matches by name, size and modification time. If several files match, compare their folders, tags and project counts in the results and choose **Use this file**. **Done** keeps all completed changes. Unresolved clips stay selected so you can search again from **Missing clips**.
- **Show restored clips in All recordings.** If a restored video is outside your library, choose **Add folder** in the results to include all supported videos in its folder and subfolders. You can leave the folder out and the clip will still be linked.
- **Remove saved clip data.** Click the X on one card or select several clips and choose **Delete data** in the header. Confirm once to permanently delete their saved edits, ratings, tags and viewing history. The video files stay intact.

## Share a highlight

Open a recording and use **Set start** and **Set end** to keep the part you want. Press **Space** on the editor background to play or pause the selection. With a button focused, **Space** activates that button. For a still image, pause on a frame and choose **Copy frame**.

To remove the recording’s audio, click the speaker beside the crop controls or beside the source time in **Edit video**. This mutes the original audio in the editor and in every export profile. Added sounds still play. If there are no audible sounds in the selection, the MP4 has no audio track. The volume control over the picture only affects preview playback.

Choose **Export** above the preview. If you’re editing layers, choose **Done** in the title bar first. The panel shows the source range and **Edited length** including speed changes, freezes and repeats. Press **Esc** to dismiss it.

### Export for Discord

Choose **Export → Discord** and set **Upload limit** to match your [Discord account](https://support.discord.com/hc/en-us/articles/25444343291031-File-Attachments-FAQ) or the [server you're posting to](https://support.discord.com/hc/en-us/articles/360028038352-Server-Boosting-FAQ). Studio starts at **20 MB** and remembers your choice.

| Upload limit | When to use it |
| --- | --- |
| 20 MB | Free account |
| 50 MB | Nitro Basic or a Level 2 server |
| 100 MB | Level 3 server |
| 250 MB | A server with the experimental Larger File Uploads perk |
| 1 GB | Nitro |

The panel updates the planned resolution and frame rate as you trim or change the limit. Choose **Fast** for hardware encoding or **Quality** for CPU encoding, then **Export clip**. Watch the preview fill in as the video encodes. Play the finished MP4 or choose **Show in File Explorer** to attach it to a message. The default export folder is `%USERPROFILE%\Videos\Pam Punk Studio`.

### Export audio only

Choose **Export → Audio only**, select **MP3** (320 kb/s) or **WAV** (uncompressed 16-bit PCM), then choose **Export audio**. Both formats use 48 kHz stereo. A minute of audio takes about 2.4 MB as MP3 or 11.5 MB as WAV.

The file follows your trim, time edits and sound layers. To save only the added sounds, mute the original audio with the speaker beside the crop controls. If the selection has no active audio, add a sound or restore the original audio before exporting. Find the file in **Exports** or choose **Show in File Explorer**.

### Send to Phone

Choose **Export → Send to Phone**. Review the resolution and frame rate, then choose **Export and send**. Studio saves the MP4 locally, checks its size and displays a private QR code. No account or mobile app is required.

1. Connect both devices to the internet. The phone can use Wi-Fi or mobile data. Studio tries a direct connection first. If necessary, a relay forwards the encrypted clip without storing it. Mobile data charges may apply.
2. Scan within two minutes and tap **Receive clip**. Keep the code off shared screens. Anyone who claims the invitation first can receive your clip.
3. Keep the page open until Studio shows **Received on phone**. The browser has verified the file. On iPhone, choose **Share → Save Video** to save it in Photos. On Android, choose **Download** and look in Downloads or your gallery. Studio suggests the same filename as the MP4 on your PC. Your phone may rename it when saving.

If the direct transfer stops, choose **Try again** and scan the new code to use the relay. If Studio cannot confirm receipt, check the phone before sending again.

The phone profile encodes HEVC with optional AAC up to 1080p and 60 fps, with a 48 MiB limit. Longer edits can reduce the bitrate, resolution or frame rate. Check that your phone and target app can play HEVC. To resend the same file, choose **Send again** or close the QR dialog and use **Send to Phone** beside **Show in File Explorer**. **Send to Phone** is also available for a finished Discord MP4 if the file is 48 MiB or smaller.

### Crop the video

In either editor, hover over the four frame icons near the trim controls to see their names. Click **Square · 1:1**, **Landscape · 16:9** or **Portrait · 9:16** to apply that crop immediately. **Original** restores the full frame.

To reposition a crop, click its highlighted icon again. Drag left or right when the source is wider than the selected ratio, or up or down when it is taller. The frame snaps to the center along that axis and stays centered on the other. Matching ratios keep the frame centered in both directions. Click the same icon again to keep the new position. Press **Esc** to cancel.

For precise placement, click inside the frame. Use the arrow keys to move one pixel, **Shift** plus an arrow to move ten or **Home** to center it. The preview, **Copy frame** and all video export profiles share the crop. Reopening the recording restores the saved trim and crop even if you removed every layer. Switching recordings discards an unconfirmed crop adjustment.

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
- **Edit an existing layer.** Click the layer name, icon or timing bar to select it. If the playhead is outside the layer, it moves to where the layer is fully visible, after any **In** animation. Click the **Edit layer** pencil to open its settings. Click the empty track to move the playhead. Like the filmstrip, it keeps playback running. Click inside the selected bar to seek there. Drag the middle of the bar to move it or either edge to adjust its duration. A dragged edge snaps to the playhead, the start and end of the video and the edges of other layers, and a thin line shows where. Hold **Alt** to drag freely. A pause or freeze changes length at its right edge. The start and end times follow the pointer. In a zoomed timeline, the view scrolls when you drag close to its edge. Text and stickers are numbered from the back of the stack, starting at **#1**. Each layer type has its own bar color, and wide bars show the layer's name. Muted, hidden and turned-off layers keep their color under stripes.
- **Delete, duplicate or hide a layer.** Right-click a layer's name or bar for **Edit layer**, **Duplicate layer**, **Bring forward**, **Send backward**, **Hide layer** and **Delete layer**. With a layer selected, press **Delete** or **Backspace** to remove it and **Ctrl+D** to duplicate it. After a delete nothing is selected, so a second click never removes another layer. A message names the deleted layer and offers **Undo** until your next change, such as muting the original audio, cropping or trimming. A copy of a sound or an effect goes right after the original, or right before it, and never plays on top of the same sound or effect, such as the original or an earlier copy. When neither side has room in the video, **Duplicate layer** is unavailable and its tooltip says why. **Ctrl+D** shows the same message.
- **Zoom in on an edit.** When your cut is a small part of a long recording, the layer editor opens zoomed to the cut. It keeps your zoom when you leave and come back to the same cut. Choose **Fit selection** beside the filmstrip to see the cut with a little context. In a narrow window, use **Timeline zoom**. Anywhere over the filmstrip or the layer rows, use **Ctrl+wheel** or pinch on a touchpad to zoom around the pointer. Use **Shift+wheel** or swipe sideways with two fingers to pan. You can also drag the time labels above the strip to pan. The view follows the playhead during playback. After you zoom or pan away from the playhead, the view stays where you put it until the playhead reaches it again. Holding a trim handle past the edge keeps scrolling the view. **Show full recording** restores the original view. Zooming and panning leave the edit and undo history intact.
- **Trim on the filmstrip.** Press and drag the thin ruler above the frames to scrub. Even when the playhead sits on a trim handle, this never trims. To trim, drag a handle by its grip on the frames. While you drag, the rest of the strip stays put and the handle stays under the pointer. Inside a **Pause** or **Freeze & Skip**, the end handle keeps the whole hold. Inside a **Reverse**, **Replay**, **Boomerang** or **Stutter**, a handle snaps to the nearer edge of the edit, also for an edit in the dimmed margins. With a handle focused, **Left** and **Right** move it one frame and skip a whole hold or repeat in one press, also one just outside the cut.
- **Adjust timing.** Click **Precise trim** at the right end of the toolbar to set the start, playhead and end times or reset the selection. **Playhead in video** counts from the start of your video, and **Recording** below the fields gives the length of the cut in the recording. **Start in recording** and **End in recording** use timestamps from the original recording, so a time you noted in OBS or ShadowPlay cuts exactly there. Focus a time field to see any additional digits down to microseconds.
- **Read the time.** Every other time in the layer editor counts from 0:00 at the first frame of your video, with or without Speed & Time edits. This includes the ruler, **Video time** beside the filmstrip, the clock on the preview, **Playhead in video** and the start and end of each layer. Footage before the cut shows negative times. The simple trim view outside the layer editor keeps recording times, including **Playhead in recording**. A time typed there shows that exact moment of the recording, also inside a **Reverse** or in footage a **Freeze & Skip** skips. **Play** then continues the edited video. When you play an edited clip there, the clock on the preview switches to **Video** time until playback returns to the recording.
- **Check the selection.** The shaded portions of layer bars fall outside the export. Hover over a warning to see whether the selection cuts off part or all of a layer. The simple timeline and export panel count fully excluded layers. Widening the selection brings them back.
- **Make room.** Scroll through the layers below the fixed video strip. Drag the divider above the timeline to resize it, or double-click the divider to reset its height. The height, the positions of the floating panels and collapsed groups stay the same when you choose **Done** and come back.
- **Finish editing.** Use **Undo** and **Redo** above the filmstrip to review changes. Choose **Done** in the window title bar to return to the clip, then **Export** when you’re ready. **Esc** steps back one level at a time: it closes the active tool, clears the grouping checkboxes, then clears the selection. With nothing left to clear, **Esc** finishes editing. In a search field, **Esc** clears the search first.

### Group layers

1. Check the boxes beside two or more ungrouped layers, such as a caption, a sticker and a sound. Checking a box leaves the active layer selected, along with its **Duplicate layer** and **Delete layer** buttons. Choose **Group** above the timeline, enter a name and click **Create group**. To add layers to an existing group instead, select the group and check the layers, then choose **Add to group**. To reuse the checked layers on other clips, click **Save as preset** beside **Group**.
2. Drag the group’s bar to move the layers together while preserving their relative timing. A group with a Speed & Time edit stops at the next time edit. Moved across another speed change or Pause, its time edit keeps its distance to the group's titles on the video, and each censor beep stays under its title. Where a beep cannot start under its title, the group stays where it is. Use the arrow beside the group name to collapse or expand its rows. You can still move a collapsed group.
3. Click the group name or its bar to select the whole group. **Duplicate group**, **Remove group**, **Delete** and **Ctrl+D** then act on every member, and removing asks first. Click a member’s row to work on that layer alone. Choose **Group → Edit group** to set **Group start** precisely, preview the group or open a member’s settings. The **Group** menu also offers **Rename group**, **Duplicate group**, **Save as preset**, **Remove from group** for the selected member, **Ungroup** and **Remove group**. **Duplicate group** places the copy right after the group, or right before it near the end, and keeps it inside the video. A copy of a group with a time edit starts once everything in the group has finished, so the original group plays exactly as before. A copied censor beep goes under its copied title, as when you move the group, so the copy can start a little later. A group of only text and stickers can also share the moment, moved aside, but a copy never plays a sound or an effect on top of the same sound or effect. Two beeps that already overlap in the group overlap no longer in the copy. When there is no room, **Duplicate group** is unavailable, and **Ctrl+D** says why. Undo and Redo bring back the group selection too. Grouping, ungrouping and adding or removing a member keep the individual layers, and the video looks and sounds the same. A layer from an older project that shows in every play of a replay becomes one layer per play when it joins a group with a time edit, and **Group** and **Add to group** say so first. Removing the group deletes them together. Deleting all but one member turns the last one back into a plain layer.

### Add text to the video

1. Pause where the words should appear. Choose **+ → Text** and type over the selected sample. A new layer lasts up to two seconds inside the trim. On the last frame of the clip, for example after playback stops there, it moves back so it keeps its length. Repeat to add another layer, or duplicate the current one.
2. Choose **Style** for Studio, Meme, Clean, Neon or Comic. Customize the font, alignment, fill, outline, background and shadow. Drag the words on the paused video. The left handle changes line wrapping, the corner changes font size and the upper handle rotates the layer. **Position** includes opacity and a reset button.
3. Drag the center of the text strip below the video timeline to move the layer. Drag either edge or edit **Text start** and **Text end** for exact timing. Like the ruler, they count from the start of your video. Trimming through an animation keeps its original timing.
4. In **Motion**, pick **Fade**, **Slide**, **Pop**, **Bounce**, **Shake** or **Spin** independently for **In** and **Out**. Set the duration and choose **Preview animation** to play just that layer's time range. For overlapping text and stickers, select a layer on the timeline and use **Bring forward** or **Send backward** to change which layer is on top.
5. Check the placement in the preview. Layers follow the selected crop. To compare the clip with and without a layer, turn on **Hide layer** in its settings or its right-click menu. A hidden layer keeps its timing and style but stays out of the preview, **Copy frame** and the export. Choose **Done**, then **Export**. Visible text is included in **Copy frame** and burned into the exported MP4. The original recording stays unchanged.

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
3. Adjust **Intensity**. Zoom, impact and fisheye effects show a crosshair on the paused video at their zoom center. Drag it, or click the video where the zoom should land. Each drag is one undo step, and **Esc** cancels it. The arrow keys nudge a focused crosshair. **Zoom center · horizontal** and **Zoom center · vertical** set the same point in percent. Use **Preview effect** to play the interval. **Turn off (keep settings)** lets you compare the original while keeping that layer's settings.
4. Combine effects on the same interval. Text and stickers stay on top. The selected crop and effects carry through to **Copy frame** and **Export**. See [all 19 effects and performance measurements](docs/effects.md).

For HDR or wide-gamut recordings, remove visible text, stickers and effects before exporting, or use an SDR (BT.709) recording to keep those layers.

### Choose preview quality

Open **Preview quality** next to the speed control. **Auto** adapts to the player and available resources. **Performance**, **Balanced**, **High** and **Ultra** limit the longest side of the playback image. The button shows the selected preset, such as **1080p** for **High**. Choose **Original** for full resolution during playback, or pause to inspect a full-resolution frame. The setting applies to normal playback and Speed & Time and leaves export settings unchanged. If saving fails, the choice still applies for this session and you can retry. [See preview settings and Windows measurements](docs/preview-quality.md).

### Change video speed and time

The **0.25×–2×** controls above the video only change playback. To change the exported clip, add a **Speed & Time** layer. Time edits need separate intervals, but you can stack captions, effects and sounds over them.

1. Stop at the action and choose **+ → Speed & Time**. Choose **Slow Motion**, **Speed Up**, **Speed Ramp**, **Pause**, **Freeze & Skip**, **Reverse**, **Replay**, **Boomerang** or **Stutter**. Each tile says what it does. If there is less room than usual, for example just before another time edit or at the end of the video, a message tells you that the edit is shorter or where it starts, and the playhead moves there.
2. Drag the edit's bar in its layer row to move it, or type the **Start** you read on the ruler. The edit keeps the same amount of footage. The ruler, filmstrip and layer bars show the result. Labelled bands on the filmstrip, such as **0.5×**, **Replay 2/2** or **Pause 1 s**, show what each part of the video does. Hover over a band, a striped hold or a dimmed margin to see what it means. Slowing down stretches the section, speeding up shortens it and repeated passes appear in playback order. For a ramp, drag either endpoint of the graph to change speed during playback. To choose the exact footage, open **Exact frames in the recording**.
3. One line under the times sums up the change, such as "1.25 s of gameplay becomes 2.5 s in your video". Use **Preview edit** to play the section. Press **Space** to play the edited selection from the playhead. **Turn off (keep settings)** excludes the edit from playback and export while keeping its settings. Turn it back on and the layers inside it return to where they were. **Mute original audio** appears only for recordings with sound.

**Speed Up** and **Slow Motion** keep voices and music at their original pitch by default. Turn off **Preserve pitch** for a higher voice when speeding up or a lower voice when slowing down. Preview at **1×** to hear the effect as it will sound in the export.

To insert a **Pause**, drag its right edge or set **Pause length** in seconds. A two-second pause adds two seconds to the clip. Click inside the striped section and choose **+** to add text, stickers, effects or sound. Drag the new layer's edges to choose when it appears. The video and original audio resume from the same point. **Freeze & Skip** also shows a still frame, but it skips the action underneath it. Its settings say how much gameplay it skips. Choose **Pause** to keep every frame.

Under **Export → Slow motion**, **No frame generation** uses only the recorded frames and is the default. For smoother motion, try **Smooth (balanced)**. Choose **Smooth (high quality)** if you can wait longer for the export. Both smooth options require a Vulkan-capable GPU. The menu appears for constant-speed SDR slow motion when the recording has too few frames for the export rate. [Frame generation](docs/speed-and-time.md#smooth-slow-motion-on-export) runs only during export and leaves preview playback unchanged.

[Read about timing, audio and performance](docs/speed-and-time.md)

### Add Sound FX

- Choose **+ → Sound FX** to search 43 original sounds across six categories. Hover to listen and click to insert at the playhead. Choose **Import** to add an MP3 or WAV file up to 15 seconds and 16 MiB.
- To cover a word or phrase, choose **Comedy → Censor beep**. The beep starts at one second. Drag either edge on the timeline to shorten or extend it, or set **Sound start** and **Sound end**. With **Lower original audio** at its default 100%, the original recording drops out for the entire beep. The beep stays on the same words when you add Speed & Time edits later: it stretches with slow motion, repeats with every play of a replay, follows a reverse and continues after a pause. A beep added on a later play covers the same words in every play, also inside a group. Other sound layers keep playing.
- **Imported** shows how much of the 128-sound and five-minute limits you have used. Choose **Remove from library** on a sound to free its slot and duration. A local archive preserves playback in existing projects and presets. This action leaves the original file in place and does not reclaim disk space.
- Slide the sound on the timeline or drag its edges to trim it. In the inspector, drag the waveform to choose another part of the same recording. **Start in sound** and **End in sound** allow precise adjustments without moving the insertion point.
- Set **Volume**, **Fade in** and **Fade out**. **Lower original audio** turns down the recording while the cue plays. A 70% setting leaves 30% of the original level. Recordings without audio don't show it. **Mute sound** keeps the layer for later. **Preview sound** plays its interval with the other layers.

### Insert or save a Fun Preset

1. Choose **+ → Fun Presets** and pick one of 34 reactions. **Studio** has 18 original reactions. **Time** has 16 more, including **Instant Replay**, **Wait for it** and **Directed by...**. The reaction plays on your video as soon as it is inserted.
2. The preset appears as a [group of layers](#group-layers). Drag its bar or edit **Group start** to move the entire reaction. Click a member’s pencil to adjust just that layer. Undoing the insertion removes every member together.
3. Choose **+ → Fun Presets → Create preset**, or **Save as preset** in the **Group** menu or beside checked layers. The list starts with the selected group, the checked layers or the selected layer already ticked. Give the preset a name and adjust the layers to reuse. A censor beep saved with its title plays under that title again wherever you insert the preset. Find it under **Saved** on any clip. Removing a saved preset leaves earlier edits intact.

Near the end of a selection, review the proposed earlier start to keep the whole preset. A Time preset also moves earlier to end before the next time edit, like a single Speed & Time edit. If there is not enough room, the dialog lists each layer to shorten or omit. Cancel to leave the timeline unchanged. A time conflict shows the occupied interval so you can choose another position.

[Read about the sound mixer, presets and export](docs/sound-fx.md)

### Save and reopen an edit

Pam Punk Studio saves the trim, crop, original audio mute setting and layers in `%LOCALAPPDATA%\Pam Punk Studio\catalog.sqlite` 450 ms after your last edit. Reopen the same recording to continue, even if you opened it outside the gallery or never rated or tagged it. The editor matches the recording by path, size and modification time. If you move a recording with layers, a rating or tags, use **Missing clips** to reconnect it. Relinking moves all projects and combines the ratings and tags in one transaction per clip. It preserves the original edit dates. The gallery shows one card per recording and opens the most recent edit. Other projects remain saved. If a file was renamed, use **Locate file**.

- If loading fails, open **Project load error** above the timeline and choose **Retry**. You can cancel and leave the saved edits untouched.
- For a damaged project, **Start fresh** asks you to confirm **Delete saved edits**. This permanently deletes the trim, crop, original audio mute setting and layers for that recording. The original video stays intact.
- **Export without layers** lets you confirm the current trim and crop and save a local MP4 with the original soundtrack. The export excludes time edits, added sounds and all visual layers. It leaves the project untouched and cannot post to TikTok.
- If saving fails when you close the app, choose **Retry** or **Cancel** to keep editing. Unsaved edits stay in memory.
- If an edit would leave a project that cannot be opened again, the editor does not save it and shows a message. The last saved version stays on disk. Undo the change to keep saving. Until then, leaving the clip asks first, whether you open another clip, go back to the gallery, close the editor, move the open clip to the Recycle Bin or close the app: **Leave without them** keeps the last saved version, and **Cancel** keeps editing.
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
| Cancel a drag, close the active tool, clear the checks, clear the selection or finish editing | Esc |
| Delete the selected layer or group outside a text field | Delete or Backspace |
| Duplicate the selected layer or group outside a text field | Ctrl+D |
| Open the actions of a focused layer row or bar | Shift+F10 or the Menu key |
| Nudge the focused zoom center of an effect | Arrow keys, with Shift for larger steps |
| Move a focused group, layer or layer edge by one frame. If it isn’t selected, the first press selects it | Left or Right |
| Focus a timeline handle | Tab, or click the filmstrip to focus the playhead |
| Move the focused marker by one frame | Left or Right |
| Apply or cancel an edit to a time field, such as **Start in recording** or **Playhead in video** | Enter or Esc |

You can also drag a video into the window or choose **Open video**.

</details>

<details>
<summary>What stays on your PC</summary>

**Sources** lists folders with recordings first, followed by empty folders you added. It skips the export folder. Click the video count to open a folder in File Explorer.

On Windows, drag a recording or saved export to move the file. The **Move to** list appears across the window from the video. The Recycle Bin takes a separate corner. Both stay in place while you drag. Slide the card over a folder until its row lights up, check the path just above or below the list, then release. Scroll with the mouse wheel or hold the pointer over a paging control. Press **Esc** or release outside both targets to cancel.

The recording keeps its saved edits, rating, tags and viewing history. Studio also preserves the file's creation date when moving it between drives that support it. Studio leaves existing files untouched if the name is taken. Choose **Undo** in the confirmation to move the video back.

Pam Punk Studio stores viewing history, ratings, tags and [edits](#save-and-reopen-an-edit) in `%LOCALAPPDATA%\Pam Punk Studio\catalog.sqlite`. An entry in `clips` identifies a file by its path, size and modification time. The [catalog schema](lib/src/catalog/catalog_database.dart) is at version 10. The `clips.viewed` flag keeps viewing history independent of ratings, tags and edits. The upgrade treats existing entries as viewed. Multiple projects can share a recording. Older versions cannot open an upgraded catalog. Each [autosave](lib/src/editor/text/caption_store.dart) updates the project and replaces its layers in one SQLite transaction. If the write fails, the last saved edit stays intact. Undo history lasts only for the current editing session.

The first time the gallery loads in each session, Pam Punk Studio reads a [catalog snapshot](lib/src/catalog/catalog_snapshot.dart) in one SQLite transaction. It matches opened recordings, ratings, ordered tags and project summaries in memory. The editor loads the full layers when you open a project. Later folder scans use the in-memory indexes. Refreshing the gallery or returning to the app checks for changes from other windows before reloading the catalog.

During that first load, cleanup checks saved paths outside the gallery scan and removes history entries for recordings that have been gone for at least 30 days. The countdown starts when you send a recording to the Recycle Bin from the app. If you remove it elsewhere, the countdown starts when the app first confirms the file is gone. Finding the same file version again cancels the countdown. A recording restored after cleanup appears as **New**.

Cleanup skips unavailable drives, **Missing clips** and any recording with a project, rating or tag. It never deletes files.

| Table | What it stores |
| --- | --- |
| `projects` | A stable project ID, recording path, size, modification time, trim, crop and last save time. Removing a clip from the catalog leaves its project intact. |
| `layers` | [One row per layer](lib/src/editor/text/layer_record.dart) with its project and layer IDs, order, type, start and end in source microseconds, and settings in `params_json`. |

Imported artwork and audio live in the adjacent `stickers` and `sounds` folders. Reimport the exact same file to reconnect missing media. [Saved Fun Presets](docs/sound-fx.md#fun-presets) live in `fun\library.json`.

The gallery caches JPEG thumbnails up to 480 pixels tall in `highlights-thumbnails` beside the executable. The default thumbnail comes from the 20-second mark or near the end of a shorter recording.

</details>

<details>
<summary>Export modes and file size</summary>

Pam Punk Studio remembers your export speed across profiles. For **Discord**, choose one of these modes.

- **Fast** uses NVIDIA NVENC, Intel Quick Sync or AMD AMF. A short test at startup checks for a working GPU encoder. If none passes, the panel explains why. If hardware encoding fails during export, Pam Punk Studio switches to x265.
- **Quality** uses the x265 `slow` preset on the CPU. At 0.15 bits per pixel or higher it uses CRF with a bitrate ceiling. Tighter budgets use two passes with a fast first pass. Size retries repeat only the second pass.

Both modes can use GPU decoding for compatible footage, including 4K AV1. Video exports use H.265 (HEVC Main) in MP4 and preserve the aspect ratio selected in the editor. The Discord profile keeps up to 60 fps and lowers the resolution cap from 1080p to 720p as the bitrate budget tightens. If the budget is still too low, it reduces 60 fps to 30 fps or 59.94 fps to 29.97 fps. The export panel shows the planned resolution and frame rate as you trim. The editor rounds recorder averages such as 59.9998 fps to a standard rate. [Frame rate research](docs/discord-frame-rate-research.md)

For Discord, Studio normally budgets 95% of the selected upload limit for video, audio and container overhead. It checks the finished MP4 before saving and retries if the file reaches or exceeds the limit. The progress dialog shows the current pass, speed and retries. Choose **Cancel** to stop, or play the finished export in the dialog.

</details>

### Post to TikTok

Open **Export → TikTok** and choose **Connect TikTok**. Check the account shown in the editor. You can still edit clips and export locally with **Discord** without signing in.

Both options work with public and private accounts. Windows releases support [Direct Post](https://dealnotedev.github.io/pam_punk_studio/tiktok/) from 1.5.1 and [Draft](https://github.com/dealnotedev/pam_punk_studio/releases/tag/v1.6.0) from 1.6.0. If you need to grant a missing permission, choose **Disconnect** and sign in again.

- **Direct Post** publishes from Windows. Choose an audience for each post under **Who can watch this video?** [TikTok’s audience options](https://developers.tiktok.com/docs/en/content-posting-api-reference-query-creator-info) may include **Everyone** on public accounts, **Followers** on private accounts, and **Friends** or **Only me** on either.
- **Draft** lets you finish on your phone. Click **Send as Draft** to upload up to 10 minutes of video. Open the notification in your TikTok **Inbox** to edit, add a caption, choose an audience and publish when ready. The desktop app sends no caption or post settings with a draft. [TikTok allows up to five pending drafts per account in any 24-hour period](https://developers.tiktok.com/docs/en/content-posting-api-get-started-upload-content).

To change the framing, [crop the video](#crop-the-video) on the timeline. Switching profiles keeps the same crop. For both **Draft** and **Direct Post**, Pam Punk Studio preserves the selected aspect ratio and limits the shorter side to 1080 pixels and the longer side to 1920. That gives up to 1080 × 1920 for portrait, 1920 × 1080 for landscape and 1080 × 1080 for square clips.

All aspect ratios support **Fast** hardware HEVC encoding and **Quality** CPU encoding with x265, the `slow` preset and CRF 14. If hardware encoding fails, the app retries in Quality with the same framing. TikTok exports support up to 60 fps with AAC at 256 kb/s when audio is present. Long clips get a lower bitrate ceiling to stay within the 4 GB upload limit. TikTok processes the uploaded file and controls playback quality.

Pam Punk Studio saves your session in Windows Credential Manager so you can reopen the app during the 24-hour session. If Windows cannot save the session, sign in again after restarting. Choose **Disconnect** to revoke access and remove the saved session.

Preview the selection in the editor. For **Direct Post**, enter an optional caption, set interactions and add any AI or brand disclosures. Third-party promotions require **Everyone** or **Friends**. Review the linked policies and click **Post to TikTok** to publish to your chosen audience.

Both **Send as Draft** and **Post to TikTok** save the MP4 in your export folder and upload it directly to TikTok after conversion. Keep the app open during upload. You can close the progress window and reopen **Export → TikTok** to follow the transfer.

After TikTok confirms receipt, automatic status checks run for up to two minutes. If they pause or the upload is uncertain, choose **Check draft status** or **Check post status**. Choosing **Dismiss** or restarting the app clears local tracking without cancelling the upload. Check your TikTok **Inbox** for a draft or your profile for a direct post before sending the same clip again.

The service keeps encrypted account credentials for the session and processes captions and post settings only for **Direct Post**. See the [implementation and release checklist](docs/tiktok-direct-post.md) for testing and approval status.

## Build

Install Flutter with Windows support and Visual Studio with the **Desktop development with C++** workload. The first Windows x64 build compiles the project's FFmpeg 9.1 profile and native video decoder with a temporary MSYS2 toolchain. It also builds the RIFE library with Visual C++ and embeds the model. Allow 5 GB of temporary disk space. Subsequent builds reuse the cached runtime.

```powershell
flutter pub get
flutter run -d windows
flutter build windows --release
```

`flutter run`, `flutter build` and the [Windows packaging script](tools/build_release.ps1) enable **Send to Phone** and **TikTok** by default at `https://dealnote.dev`. Use `--dart-define=PAM_TRANSFER_ORIGIN=` to disable phone transfers or `--dart-define=PAM_TIKTOK_API=` to disable TikTok. For local video and audio exports only, run `flutter build windows --release --dart-define=PAM_TIKTOK_API= --dart-define=PAM_TRANSFER_ORIGIN=`. See the [production service](backend/README.md#hosted-production) and [local Sandbox instructions](backend/README.md#local-sandbox-reference).

Run the executable from `build\windows\x64\runner\Release`. Keep the DLLs and the `data`, `ffmpeg` and `licenses` folders beside it. The gallery, editor and export window share [one player](lib/src/editor/source_player.dart). Its native decoder, `pam_preview.dll`, uses the same FFmpeg libraries as the bundled `ffmpeg.exe` and `ffprobe.exe` in `ffmpeg\bin`. The build replaces the installed `ffmpeg` folder, including runtime DLLs and license notices.

See the [FFmpeg build notes](https://github.com/dealnotedev/pam_punk_studio/blob/master/docs/ffmpeg-build-research.md) for runtime features and distribution requirements. To package the app with its updater, follow the [Windows release guide](https://github.com/dealnotedev/pam_punk_studio/blob/master/docs/windows-releases.md).
