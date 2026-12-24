# Speed & Time

[Watch the result](images/time-demo.mp4) · [Open the speed controls](images/editor-time.png) · [Browse the Time presets](images/editor-time-presets.png)

## Edit a section

Choose **Edit video** and pause at the event. Open **+ → Speed & Time** above the filmstrip and hover over a tile for a motion preview. Click to add the edit. Drag its bar in the layer rows to move it. The ruler, filmstrip, playhead and layer bars all follow the edited sequence. A labelled band above the frames marks every pass of an edit, such as **0.5×**, **0.5× → 2×**, **Reverse**, **Replay 2/2** or **Pause 1 s**. A small tick at the end of a **Freeze & Skip** marks where the skipped footage resumes. The dimmed margins show the unused parts of the recording. Hover over a band or margin for a short explanation. Every time in the layer editor counts from 0:00 at the first frame of the edited video. Footage before the cut shows negative times. With the playhead focused, **Left** and **Right** move one frame of the edited video, counted from 0:00, or one frame of the recording in the dimmed margins. A press that would cross the start or end of the cut stops there first, so it never skips footage, also when the cut starts or ends with a **Reverse**. On the end of the cut the playhead rests exactly there and the preview shows the recording from that point, so the next press goes on into the margin. When the cut ends with the recording, no margin follows. The preview then shows the last frame of the video there, and the playhead rests on that frame, as at the end of playback. A focused edge of a layer bar, time edits included, moves one frame of the edited video too. Each press on an edge, such as the end of a **Pause** or a speed change, adds or removes one frame of the video, also when the edge lies between two frames, like a **Pause** added with the playhead between them, and after a trim that starts between two frames of the recording.

Adjacent time edits can touch. For example, place the playhead anywhere on the still frame of **Pause** and choose **Slow Motion** to slow down the action from the first resumed frame. The same works on a **Freeze & Skip** and on the last frame of an edit, where **Preview edit** stops. If there is less footage available than the default length, the edit stops at the next time edit or the end of the cut and a message says how long it is. With less than a quarter second left, it ends at that boundary instead and reaches back toward the previous edit. At the end of the cut, the new edit also moves back to fit into the free footage before the end. In both cases the playhead moves to its start and the message says where it begins.

**Start** and **End** in the inspector match the ruler. Type a new **Start** to move the edit there. It keeps the same footage and stops at the neighboring time edits. Below them, one line sums up the edit, for example "1.25 s of gameplay becomes 2.5 s in your video". Times show milliseconds. Focus a field or use the copy buttons to get the full timestamp, including fractional milliseconds. **Exact frames in the recording** opens **Start in recording** and **End in recording**, which select the original footage to process. To close a gap before a pause, choose **Align to previous end**, or paste or type the previous edit's **End** into **Pause at**. A time typed in milliseconds that lands within a millisecond of a neighbor snaps to it. When the pause already touches both neighbors, the inspector confirms the alignment and keeps **Pause length** editable.

When **Pause** touches an active **Slow Motion** on each side, drag the body of the pause to choose a different frame or type the video time in **Pause at**. The two adjoining edges light up during the drag. One slow motion gains the footage the other gives up. The pause keeps its length. Equal speeds keep the video length unchanged. Different speeds can change it. Independent stickers, titles, effects and sounds keep their video times as long as they fit. **Esc** cancels the drag and **Ctrl+Z** undoes all three changes together. To hold the same frame for longer or shorter, drag the single grip on the right.

A typed position that overlaps another time edit is rejected, including **Group start**. The warning gives the occupied interval on the edited timeline. Other drags stop at the neighboring time edit, also for a group that contains one, and show the same warning while the group is blocked. Time edits that are turned off keep their position reserved. Text, stickers, effects and sounds can overlap any time edit.

| Mode | What happens to the selected section |
| --- | --- |
| Slow Motion | Plays at half speed by default. Choose a steady speed or ease into and out of it. |
| Speed Up | Starts at 2×. At 8×, eight seconds take one second. |
| Speed Ramp | Changes speed along a selected curve. Drag either graph handle, use the shortcuts or swap the endpoints. |
| Pause | Stops the action on the frame on screen where you add it, for 50 ms to 10 s. Video and original audio resume at the point of insertion. |
| Freeze & Skip | Shows the frame on screen at its start for 50 ms to 10 s and skips the rest of the section. The inspector says how much gameplay it skips. The recording is silent during the hold. |
| Reverse | Plays the frames and original sound in reverse order. |
| Replay | Plays the interval 2–8 times in total. |
| Boomerang | Plays forward, backward, then forward again. Each pass includes both endpoints. |
| Stutter | Repeats a short burst. The default is four plays of 120 ms each. |

The sliders in **Slow Motion**, **Speed Up** and **Speed Ramp** snap to 47 speeds from **0.125×** to **8×**. The tall center mark is **1×**. Each large mark to the right doubles the speed, and each one to the left halves it. Use the buttons for the seven main speeds or the arrow keys to move one step at a time. Both handles on the ramp graph use the same steps.

### Choose a speed curve

In **Slow Motion**, choose a speed below 1× and find **Speed curve** below the speed buttons. The selected speed applies throughout the middle of the section. Each transition takes one quarter of the section's duration in the finished video. The original frames stay selected when you change curves.

| Slow Motion curve | First quarter | Middle half | Last quarter |
| --- | --- | --- | --- |
| Constant | Selected speed | Selected speed | Selected speed |
| Ease In | Slow down from 1× | Selected speed | Selected speed |
| Ease Out | Selected speed | Selected speed | Return to 1× |
| Ease In-Out | Slow down from 1× | Selected speed | Return to 1× |

For example, select 1.25 seconds of footage at **0.5×**. **Constant** takes 2.5 seconds. **Ease In-Out** takes 2 seconds, with half a second for each transition and one second at half speed. **Constant** is the default for new edits and projects saved before Slow Motion had curves.

Select a **Speed Ramp** and choose **Speed curve**. Drag the ends of the graph to set the starting and ending speeds. Each horizontal grid line above the previous one doubles the speed. The graph spans the time the section takes in the finished video.

The same 1.8 seconds of footage, starting at 0.5× and ending at 2×, plays differently with each curve.

| Curve | How speed changes | Video length |
| --- | --- | --- |
| Linear | Changes at a constant rate. This is the default for new and older ramps. | 1.44 s |
| Ease In | Stays near the starting speed longer, then changes faster. | 1.8 s |
| Ease Out | Changes quickly, then settles near the ending speed. | 1.2 s |
| Ease In-Out | Changes gently at both ends and fastest in the middle. | 1.44 s |

Swapping the speeds keeps the curve. For a fast approach that settles into slow motion, try **Ease Out** from 2× to 0.5×. Choose **Preview edit** to check the timing. The selected recording frames stay the same when you switch curves.

### Find a sound on the timeline

Click or drag along the waveform under the filmstrip to seek. In the layer editor, zoom with **Ctrl+wheel** over a peak to place a cut or a reaction. The waveform shows the original recording before mixing in Sound FX or lowering the recording for a cue. Gray peaks mark muted audio. A hold leaves a gap, a reverse mirrors the peaks and a replay shows them on every pass. The dimmed margins keep the original recording speed.

The [waveform reader](../lib/src/media/source_waveform.dart) scans the first audio track in the background. The strip stays usable while it works. Recordings without an audio track skip the scan. The reader keeps the strongest peak across both channels in about 5 ms of audio per bin, widening the bins for very long recordings to keep the index within 4 MiB. The editor reuses up to four recent indexes in memory, checking the recording path, size and modification time.

### Adjust a speed range

Drag either end of a **Slow Motion**, **Speed Up** or **Speed Ramp** bar to change which frames use that speed. A thin line marks the original edge. The readout shows the new range, its length and the change in total video length. Extending a 4× section by one second uses four more seconds of the recording, so the finished video gets three seconds shorter.

The ruler keeps its scale when you release the handle. If the video gets shorter, the blank space after the recording is outside the video. If the end moves out of view, use **Show full recording** or **Fit selection** to see it. Hold the pointer near the edge of the timeline to scroll. A snap label identifies the point you reached, and a warning explains when a boundary stops you. Hold **Alt** to skip snapping. **Esc** cancels the drag and restores the previous view. **Ctrl+Z** undoes a completed drag in one step.

## Smooth slow motion on export

Set a **Slow Motion** section to **0.25×** or **0.125×**, then open **Export**. Under **Slow motion**, choose how to fill the gaps between recorded frames. Studio remembers the choice across Discord, TikTok and Send to Phone, independently of **Export speed**.

- **No frame generation** is the default. It holds each recorded frame until the next one is due.
- **Smooth (balanced)** uses RIFE to generate each missing frame in one pass. Start here for faster exports with frame generation.
- **Smooth (high quality)** uses RIFE to predict the same frame in both directions and blend the results. Export takes longer. Check fast motion for double edges or softened details.

Frame generation runs only during export. The editor preview still uses the recorded frames. Each option keeps the same clip length, output frame rate and audio timing. Both RIFE presets require a Vulkan-capable GPU even with **Quality** encoding.

The menu appears when a slow section has at least two source frames and needs more frames at the selected speed. For example, 60 fps footage at 0.25× supplies 15 recorded frames per second of output. At 0.125× it supplies 7.5 on average. Both leave gaps in a 60 fps export. At 0.5×, a 120 fps recording already supplies all 60.

Both smooth modes follow the **Slow Motion** curve, even if the transitions skip frames while the middle needs extra ones. Variable **Speed Ramp** edits, reverse playback and holds skip frame generation. The menu stays hidden for HDR and wide-gamut recordings that require color conversion.

Each section holds its own last frame. On a hard cut inside a section, RIFE holds the earlier picture if the change exceeds its threshold. If RIFE fails, the export stops. Check the driver and Studio installation, or choose **No frame generation** and export again.

## Add a layer during a pause

1. Move to 5.000 s and add **Pause**. Drag the right edge of its bar to 7.000 s or set **Pause length** to 2 seconds. The striped filmstrip shows the added time. Drag the rest of its bar, including the left edge, to move the pause.
2. Click at 5.500 s and choose **+ → Text**. The caption starts half a second into the pause. Its initial end stays inside the hold. Within half a second of the end of the hold, the new caption moves back so it still covers the end of the hold. Drag its right edge to 6.500 s to hide it before playback resumes, or extend it into the following action. A caption that ends with the hold keeps covering it when you make the pause longer. Near 7.000 s the edge snaps to the end of the pause, so the caption ends exactly when playback resumes. Hold **Alt** to place it freely.
3. Add a sound or a visual effect at any other point in the hold. Sounds keep playing across the end of a pause or freeze, up to the end of the cut. Press **Space** to play from the cursor. At 7.000 s the recording continues from the original 5.000 s frame.

The same controls work inside a particular replay or backward pass. A layer from an older project can appear in every play of a replay. It stays one layer: clicking one play selects all of them, and moving, retiming, deleting or duplicating it changes every play. **Preview edit** plays the selected section. Pausing and selecting a visible caption or sticker keeps the current position in the result. The speed control on the video only changes monitoring speed.

**Preserve pitch** is on by default for **Speed Up** and **Slow Motion**, including edits saved before the switch was available. Each section remembers its own setting. Leave it on for natural voices. Turn it off to raise the pitch when speeding up or lower it when slowing down. At 2×, turning it off raises the recording by one octave. Preview at **1×** to hear the exported speed and pitch. **Speed Ramp** still changes pitch as the speed varies.

**Mute original audio** silences the recording inside the edit. Recordings without audio hide both audio switches. Added sounds keep their original pitch and play for their selected length, subject to the final cut. A **Censor beep** stays on the words it covers by stretching with slow motion, repeating with each replay and continuing after a pause.

## Time presets

![The Time library with input and output duration on every card](images/editor-time-presets.png)

**+ → Fun Presets → Time** has 16 editable recipes. **Directed by...** and **To Be Continued** combine a freeze, monochrome effects, titles and original synthesized musical cues. **Wait for it** slows down before the reveal. **Instant Replay** and **What just happened?** repeat the action with timed zooms. The other recipes are Reverse Card, Out and Back, Lag Spike, Speedrun, Slow Clap, Exhibit A, Memory Lane, Buffering, Zero to Hero, Final Boss and Double Take.

Choosing a recipe inserts all members in a single undo step. Like a single edit, a recipe moves earlier or is shortened to end before the next time edit. The dialog shows the change before anything is added. Move the group, open a member to customize it, or save a selection as a new preset. Group members follow the relative timing of the whole reaction. For example, a zoom scheduled halfway through a two-play replay starts with the second play. A censor beep in the group instead covers the same words in every play. Moving or retiming one member keeps it in step with the reaction. Grouping, ungrouping, **Add to group** and **Remove from group** never change the video. A layer that would play at a different time moves to the video clock where it plays now, one layer per play. Each play then changes on its own, so **Group** and **Add to group** say so before they split a layer. A sound that would run past the end of the video is cut at the end, where it stops playing anyway. A member that the cut hides, because its part of the reaction was trimmed away, is turned off when it leaves the group, so it does not suddenly appear. **Create preset** saves such layers the same way, so an inserted preset plays like the layers it was saved from.

![A reopened project with a ramp followed by a monochrome freeze and titles](images/editor-time-combined.png)

The [demo](images/time-demo.mp4) starts with a six-second 360 × 640 recording at 30 fps. A ramp from 0.25× to 1.4× covers 0.600–2.400 s. **Directed by...** replaces 2.680–5.130 s with a 3.100 s hold. The player and export both yielded 211 frames. The editor wrote HEVC with AAC. The browser copy uses H.264 and the exported audio stream.

## Timing model

### Following an edit through the editor

1. [LayerTiming](../lib/src/editor/text/layer_timing.dart) starts with the original layer and the bar the user picked. A drag snaps on the ruler, a key steps through video frames and an exact recording field supplies a recording edge. The grip and screen reader share the proposed interval. A trim drag displays the recording edge it will commit on release, projected onto the ruler frozen at pointer down.
2. [CaptionController](../lib/src/editor/text/caption_controller.dart) owns the ordered layers and selection. Each history entry holds the map for its cut. Changing an overlay reuses that map. A time edit changes the map before independent layers move. Drag updates use the state at pointer down. Trying successive values on one edit keeps the original layers and map, so changing back recovers positions that no longer fit in the shorter version.
3. A gesture publishes intermediate positions for preview. Release records one undo step and queues a project write. Cancel restores the starting snapshot, including the selected play, beep offsets and the origin of a previous timing adjustment. When a trim hides the selected play, the inspector and keyboard both use the first available bar. Grouping checkmarks are outside history.
4. [TimeMap](../lib/src/editor/time/time_map.dart) keeps every recording reservation in `edits`, including bypassed and trimmed edits. Only active edits contribute `sections`. Each section owns its clipped recording range, its interval on the ruler and the exact passes it contributed to [TimePlan](../lib/src/media/time_plan.dart). A Pause reserves one microsecond for collision checks and consumes zero footage. The resumed picture belongs to the recording. It is never a second pass of the Pause.
5. Preview and [ProjectExport](../lib/src/editor/project_export.dart) take the map of the selected revision. `TimePlan.frames` converts its passes to frame ranges for both playback and FFmpeg. A pass may contain zero output frames. Saving writes the cut, crop, audio setting and layer records, including any suspended edges. Reopening reconstructs the map from those records.

### Coordinates and editing rules

- [TimeMap](../lib/src/editor/time/time_map.dart) intersects time edits with the source trim and builds ordered passes on a zero-based output clock. The editor places that clock after the leading trim margin and shows every position relative to the start of the cut, through [VideoClock](../lib/src/editor/video_clock.dart). Precise trim **Start in recording** and **End in recording** keep recording time. A pause consumes no source time. Trimming into a ramp applies both endpoint speeds to the remaining source span. Trimming into a grouped preset keeps each member on the same play or moment of the hold. A member's timestamps mark its place in the whole reaction, so the title on the second play of **Instant Replay** stays on what remains of that play, also with an end typed inside the replay. Members on footage that was cut away from their play disappear, and a sound in the preset fires only when its play still shows its first frame. A **Censor beep** covers its own words on every play, also in a group with a time edit, instead of spreading over the whole reaction. Layers on footage that a Freeze & Skip skips appear on the hold in proportion to their place in the skipped span.
- A trim handle can't cut through a hold or a repeat. Ending the clip inside a **Pause** or **Freeze & Skip** keeps the whole hold, and a start inside one snaps to the nearer side. Inside a **Reverse**, **Replay**, **Boomerang** or **Stutter**, both handles snap to the nearer edge of the edit, so the frames before the handle never change. Speed changes follow the pointer. The same holds for an edit in the dimmed margins: a handle dragged into it goes to its nearer edge, and an end keeps a whole hold. While you drag, the handle shows where the cut will land. An end inside a **Speed Ramp** or a curved **Slow Motion** section can move a little on release because the curve fits the remaining footage. An end dropped where a speed change meets a following **Reverse** keeps the Reverse out. The arrow keys move a trim edge one frame at a time, stop on the edges of time edits and skip a hold or repeat in one step, so each press changes the clip. This includes an edit just outside the cut. When the shortest clip length would stop the edge inside a hold or repeat, it stays where it is. A dragged handle, **Set start** and **Set end** go to the side of that edit the shortest clip allows instead. The shortest clip is 100 ms of the recording, however long it plays in the video. A dragged handle stops at that limit too, so it stays where it is on release. Screen readers announce the recording time that the next press sets.
- Layers already attached to footage follow it through changes in speed and repeated passes. Layers added on the edited timeline use independent result timestamps in microseconds. Censor beeps are the exception. A beep masks the recording's own audio, so it is stored on the recording like a time edit, wherever you place it on the video. It covers the same words in every pass, and grouping or ungrouping never changes what it covers. A beep placed or dragged on a later play goes onto the footage that play shows. On a backward play it covers the footage that plays from its start, which runs backward, when enough of that play is left. Otherwise it starts later, never before the playhead. At the end of the video, when nothing plays after that play, it still covers the footage that plays from its start, and some that played before. When the recording has too little footage before it for that, no beep is added. A beep cannot start partway through a Pause hold, so a beep moved with the arrow keys, alone or in a group, skips the hold. Editing the timing of one occurrence moves every occurrence through the edited pass, so the layer stays one object. [Output ripple](../lib/src/editor/text/output_ripple.dart) moves later layers when the duration of a time edit changes.
- The ripple keeps result-time layers in place:
  - When a move, an edge drag, a typed time or a trim changes which footage an edit covers, a layer inside it stays on its frame and in the same play. A layer on footage that the edit no longer covers stays on that footage, which now plays once at normal speed. Only footage that leaves the cut puts it on the nearer edge of the edit. A sound keeps its full length.
  - A layer that ends with a hold, or covers a whole edit such as every play of a Replay, grows and shrinks with it when the hold, speed or number of plays changes. Layers that end earlier in the hold keep their place when it grows.
  - Reverse keeps the length of its footage, so adding, moving or removing it leaves layers where they are. A new Boomerang or Replay puts them on the first play.
  - A Pause added or moved under the first frame of a layer shows the layer during the hold.
  - Turning off or trimming away an edit saves where its layers start and where they end inside it. Each end is saved on its own, so a layer that starts in one hold or play and ends in another gets both ends back, whatever order you turn the edits back on in. A layer that starts before the edit and ends inside it keeps its start on the earlier footage and gets its end inside the edit back. If the edit now starts before that layer, the layer stays on its own footage. Sounds keep their length from their first frame. Turning the edit back on restores them, also after reopening the clip.
  - Trying Pause length, Freeze length, Repeat or Speed values and going back to the first one puts every layer back, as long as you change nothing else in between. Each value is still a separate undo step.
  - When the video gets shorter, a sound keeps its first frame and stops at the end of the video, with shorter fades if needed. It remembers its full length and fades. When the video gets longer again, for example when you turn an edit back on, trim the end back out or make a hold longer, the sound plays to its full length with its own fades again, also after reopening the clip. One exception: a sound that starts in the part of a hold that a shorter hold removes moves to the end of that hold. If you change something else or reopen the clip before you make the hold longer again, the sound then starts after the hold, so the end of the video can still cut it. Moving or trimming the sound or changing a fade while it is cut keeps it as it is. A key press or drag that cannot move it, such as **Right** on its end, changes nothing.
- A ramp lasts for the recording length divided by its [mean speed](../lib/src/media/speed_curve.dart). For starting speed **a** and ending speed **b**, Linear and Ease In-Out average **(a + b) / 2**, Ease In averages **(2a + b) / 3** and Ease Out averages **(a + 2b) / 3**. [TimePass](../lib/src/media/time_plan.dart) integrates the speed curve to find the source position and inverts that mapping for seeking. Video and audio boundaries use absolute frame and sample indices.
- [TimeFilters](../lib/src/media/time_filters.dart) samples up to 240 source frames per second before applying the output rate. At half speed, one second of 120 fps footage supplies 120 distinct frames for a two-second 60 fps export. Output frame *k* shows what plays at *k* / fps, so pass edges, layers and effects switch on the same frame. Pass edges are placed once over the whole video, so the plays of a repeat can differ by a frame. At 30 fps, three 817 ms passes receive 25, 25 and 24 frames, and three 803 ms passes 25, 24 and 23. Memory and disk modes match the preview. Footage between time edits keeps the recording's frames. Each output frame shows the recording frame on screen at that moment, also when the export uses another frame rate, so an edit placed between two frames never moves the footage before or after it. A hold freezes the frame on screen at its start, the same frame as the preview. A recording at twice the export rate keeps every second frame.
- Audio uses independent 48 kHz boundaries. A Speed Ramp uses up to 64 audio windows, targeting 30 ms each. Slow Motion uses up to 16 windows per transition and one continuous stretch at the selected speed. The mixer applies cues and ducking on the edited clock. A sound attached to footage fires whenever a pass shows its first frame, also in a backward pass. A backward pass shows a frame from when its playhead passes the frame above it, so the sound starts as that frame appears. A sound on the first frame of a Reverse that ends the video plays from its last frame, and the video end cuts its tail. A sound that is already playing does not restart when a replay or reverse begins. Source-timed visuals merge adjacent pieces across rate changes.
- A visible layer falling between output samples gets the nearest frame inside the trim. The export dialog lists affected spans in output time and flags consecutive layers that would appear together. Fully trimmed or disabled layers stay out of the export.
- [TimePreview](../lib/src/editor/time/time_preview.dart) uses [PlaybackClock](../lib/src/editor/time/playback_clock.dart) to choose a source frame for each output frame. The same clock drives foreground layers, effects, sounds and the timeline. A rate change keeps the current source position. A repeat count change keeps the current pass when it still exists. Undo, redo, bypass or removal of another edit keeps the playhead on the same play of a repeated frame and at the same moment of a hold.
- [SourcePlayer](../lib/src/editor/source_player.dart) shares one [FrameDecoder](../lib/src/editor/time/frame_decoder.dart) across playback of the recording and time edits. The decoder runs [FFmpeg](../windows/ffmpeg/pam_preview.c) on a separate isolate. Reverse playback decodes short windows in forward order and displays them backwards. [Preview quality](preview-quality.md) controls playback resolution. Available graphics memory determines the cache size, up to 180 images. The clock addresses up to 240 source frames per second and skips intermediate requests when decoding falls behind.
- [LinearPcm](../lib/src/editor/time/linear_pcm.dart) streams Slow Motion and Speed Up edits through the same 48 kHz stereo filters as export. With **Preserve pitch** on, each `atempo` stage runs between 0.5× and 2×. With it off, the sample rate changes with speed. [LivePcm](../lib/src/editor/time/live_pcm.dart) caches source audio for jumps, ramps and reverse playback. [LiveAudio](../lib/src/editor/time/live_audio.dart) applies ducking and mixes in the scheduled cues on the edited clock. A missing audio device leaves video playback available. Neither video nor audio needs a temporary preview file.
- Export reads the original source directly. Crop and scale precede the timing graph, then source effects and foreground overlays run on the edited clock. Software two-pass encoding, size retries and hardware fallback share the same graph. Projects without active time edits retain their normal path.
- [FrameInterpolation](../lib/src/export/frame_interpolation.dart) lists the slow motion options. [TimePlan](../lib/src/media/time_plan.dart) uses the same frame counts for the menu and the export graph.
- [TimeFilters](../lib/src/media/time_filters.dart) passes the exact frame counts, output rate and selected preset to each eligible section. The two presets share the same embedded model. [Preset measurements](ffmpeg-build-research.md#preset-experiments) cover reconstruction error and export time.
- When RIFE is selected, [pamrife](../windows/ffmpeg/vf_pamrife.c) processes each eligible pass before effects and overlays. It preserves frames that land exactly on the output grid and runs RIFE 4.26 through ncnn and Vulkan for intermediate positions. An encoder retry keeps the selected mode. A RIFE failure never triggers an automatic switch to repeated frames.
- A reverse or repeated interval exceeding 256 MiB of decoded YUV420 frames uses [pamloop](../windows/ffmpeg/vf_pamloop.c). The filter stores one copy per interval in the private job directory. Windows deletes the file on close, including process termination. Allow approximately 1.5 × width × height × source frames in scratch bytes. At 3840 × 2160 and 60 fps, one second needs about 712 MiB of free space.

## Hardware preview on Windows

All modes, including time edits in Fun Presets, share the same video path. The [Windows runner](../windows/runner/preview_textures.cpp) identifies Flutter's graphics adapter. The [decoder](../windows/ffmpeg/pam_preview.c) opens a D3D11VA device on that adapter and requests hardware frames from FFmpeg. During a seek it can skip non-reference H.264 and HEVC pictures that occur before the requested interval. Reverse starts with a short window of preceding frames and fills earlier windows during playback.

The [D3D11 video processor](../windows/ffmpeg/pam_surface.h) crops out padding, scales, rotates and converts NV12 or P010 frames to preview-sized BGRA textures. The worker keeps these textures in its bounded cache and copies each requested image to one persistent shared DXGI texture on the GPU. Flutter displays it under the existing effect and foreground layers. Ordinary playback sends no pixel buffers through Dart. **Copy frame** reads a preview-sized image back when requested. The cache limit covers image data. Decoder surfaces, driver allocations and the shared display texture use additional memory.

The hardware path supports SDR with BT.601 or BT.709 color matrices, subject to the driver's codec and video processor capabilities. Missing adapters, unsupported profiles, PQ or HLG transfers, unsupported matrices, decoder errors and texture registration or presentation failures select software playback for the clip. The worker retries the requested position and releases the abandoned cache. Audio mixing stays on the CPU. The **Fast** and **Quality** export settings remain independent of preview acceleration.

## Performance on Windows

The December 15, 2026 runs used an i7-13700K, RTX 4080 and bundled FFmpeg 9.1 on Windows.

### Live preview at 540p

The original comparison below used the size now called **Performance**. See [preview quality measurements](preview-quality.md#windows-measurements) for tests through 4K.

We compared the software player in `bbc6029` with D3D11VA in the Windows release runner. Each build opened the same nine-second H.264 sources at 60 fps, with three independent processes per build and resolution. The inputs used 8-bit 4:2:0 BT.709, a keyframe every second, B-frames and stereo AAC. Each process opened a fresh decoder, then played all eight default edits in the same order at different positions. The preview was 960 × 540 for both inputs. Audio monitoring was muted. The test includes the player and Flutter rendering, with no gallery or foreground effects.

Values read **previous software player → hardware player**. Each entry is the median of three runs. First-frame timing ends at the end of the Flutter frame containing the first image. The cold column includes opening the decoder and registering the texture. Switching is the median across the eight edits after opening. The full editor starts reading nearby frames as soon as the panel opens, which can hide some of the cold cost.

| Input | Cold first frame (ms) | Switching (ms) | CPU seconds per second | CPU reduction | Sampled working set (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1080p60 | 43.6 → 63.5 | 30.6 → 10.6 | 0.464 → 0.128 | 72.4% | 369 → 222 |
| 4K60 | 52.5 → 84.6 | 76.8 → 19.3 | 1.075 → 0.208 | 80.6% | 533 → 385 |

CPU time covers the runner process, including the decoder and Flutter threads, from the first image to the end of each playback window. A value of 1.0 corresponds to one logical core fully occupied. The aggregate weights each mode by elapsed playback time, excluding the cold run. Memory is the largest process working set sampled at the ends of the windows. It excludes dedicated video memory, where the accelerated player now stores its frame cache.

| Input | Mode | First Flutter frame (ms) | New images/s | Longest gap (ms) | CPU seconds per second |
| --- | --- | ---: | ---: | ---: | ---: |
| 1080p60 | Speed Up | 23.9 → 10.0 | 59.7 → 59.7 | 23.3 → 22.1 | 0.55 → 0.13 |
| 1080p60 | Slow Motion | 41.1 → 23.9 | 29.3 → 29.3 | 41.5 → 36.3 | 0.21 → 0.09 |
| 1080p60 | Reverse | 68.0 → 9.7 | 59.7 → 59.7 | 23.1 → 28.9 | 0.63 → 0.12 |
| 1080p60 | Speed Ramp | 29.2 → 10.1 | 54.2 → 54.5 | 41.3 → 38.5 | 0.40 → 0.16 |
| 1080p60 | Replay | 24.6 → 10.0 | 59.5 → 60.0 | 22.6 → 22.3 | 0.36 → 0.09 |
| 1080p60 | Boomerang | 29.0 → 9.0 | 58.4 → 58.8 | 50.5 → 42.8 | 0.56 → 0.14 |
| 1080p60 | Stutter | 34.5 → 12.6 | 54.6 → 54.6 | 34.7 → 35.0 | 0.22 → 0.11 |
| 1080p60 | Freeze Frame | 20.1 → 9.5 | 0.0 → 0.0 | — | 0.02 → 0.13 |
| 4K60 | Speed Up | 64.6 → 19.1 | 59.7 → 59.7 | 23.1 → 22.6 | 1.42 → 0.15 |
| 4K60 | Slow Motion | 125.2 → 97.1 | 29.3 → 29.3 | 38.5 → 36.1 | 0.51 → 0.10 |
| 4K60 | Reverse | 195.5 → 22.5 | 59.7 → 59.7 | 29.5 → 34.7 | 1.71 → 0.46 |
| 4K60 | Speed Ramp | 81.1 → 24.5 | 53.8 → 54.2 | 58.6 → 37.0 | 0.92 → 0.14 |
| 4K60 | Replay | 65.6 → 15.0 | 59.5 → 59.6 | 23.7 → 22.4 | 0.59 → 0.10 |
| 4K60 | Boomerang | 70.9 → 12.1 | 58.8 → 59.2 | 35.0 → 46.7 | 0.96 → 0.24 |
| 4K60 | Stutter | 107.0 → 50.0 | 56.9 → 54.7 | 34.4 → 33.5 | 0.37 → 0.11 |
| 4K60 | Freeze Frame | 6.1 → 9.7 | 0.0 → 0.0 | — | 0.09 → 0.06 |

Speed Up at 2× and Reverse each ran for 3.5 seconds. At half speed the player holds each source image for two output frames. Freeze Frame sends one image and holds it, so there are no subsequent image updates. The 420 ms Stutter window is particularly sensitive to one frame landing outside the sample. A texture update counts a new image sent to Flutter. These timings do not measure physical display latency.

The CPU savings were largest during continuous 4K playback. Opening a fresh GPU device took longer at both resolutions. Some maximum gaps also increased, including 4K Boomerang. The figures describe this machine and these clips. File structure, drivers and memory pressure affect seeks and playback.

The [benchmark target](../tool/preview_benchmark.dart) includes the exact fixture generation and launch commands. Set `PAM_PREVIEW_CPU=1` to exercise the current software fallback. The recorded baseline used the original player from `bbc6029` with the same cases and a listener on its image notifier. The GPU runs verified that every new image used a texture. Separate captures of the Flutter output and **Copy frame** on the same hold differed by a mean of 1.03 and 1.16 RGB levels out of 255 for the two resolutions after matching the window dimensions.

### Export

With a five-second synthetic H.264 input at 1080p60, the TikTok NVENC export took 2.578 s without edits, 2.618 s for Reverse, 3.301 s for Boomerang and 2.701 s for Speed Ramp. Each effect occupied 1.100–1.900 s. Boomerang produced 6.6 s of output. The ramp ran from 0.5× to 1.5×. Each measurement covers a single export, excluding fixture creation and hardware detection.

A separate filter-only comparison used 48 synthetic 3840 × 2160 frames at 30 fps with null output. In-memory reverse used 586.8 MiB peak and took 304 ms. The disk filter used 131.9 MiB and took 569 ms. The disk strategy trades I/O for lower peak memory on large reverse and repeat regions.

## Validation

The Windows editor played all eight modes, kept playing through 18 successive ramp changes, inserted **Directed by...** and exported the result. Decoder tests use numbered frames to check reverse order, seeking across a variable-rate gap, delayed B-frames and display rotation. The machine had no audio output device. Audio verification used decoded samples, including frequency, reverse order, mute, cue placement and ducking. Hardware speaker latency remains unmeasured.

Run from the repository root with the bundled Windows FFmpeg built and a separate full FFmpeg and FFprobe on PATH for fixture generation and independent decoding.

```powershell
flutter build windows --release --no-pub
flutter test --no-pub --dart-define=PAM_TEST_TIME_EXPORT=true test/source_player_test.dart test/frame_decoder_test.dart test/live_audio_test.dart test/playback_clock_test.dart test/time_export_test.dart test/time_map_test.dart
flutter test --no-pub --dart-define=PAM_BENCH_TIME=true --dart-define=PAM_BENCH_TIKTOK=true -r expanded test/time_benchmark_test.dart
```

For the opt-in hardware suite, add `--dart-define=PAM_TEST_GPU_PREVIEW=true` alongside `PAM_TEST_TIME_EXPORT`. These tests require a D3D11 adapter with H.264, HEVC Main 10 and AV1 support. Fixture generation uses libx264, libx265 and libaom-av1. The tests verify device frames, rotation, seeks, cache eviction and software recovery. Run `flutter test --no-pub test/preview_texture_test.dart` for the adapter-independent texture lifecycle tests.

Run `flutter test --no-pub test/frame_interpolation_test.dart` to check pass selection and frame counts without a GPU. After building the Windows runtime, use a Vulkan-capable GPU to check both presets at 0.25× and 0.125×, including section endings, timestamps and audio in exported MP4s.

```powershell
flutter test --no-pub --dart-define=PAM_TEST_RIFE=true test/time_export_test.dart
```

Omit `PAM_BENCH_TIKTOK` to measure the Discord budget. Set `SOUND_TEST_GENERATOR` to the full FFmpeg executable and `SOUND_TEST_FFMPEG` to the bundled executable when using alternate paths.
