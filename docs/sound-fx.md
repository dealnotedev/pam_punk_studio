# Sound FX and Fun Presets

[Watch the demo](images/sound-demo.mp4) · [See the mixer](images/editor-sounds.png) · [Browse reactions](images/editor-presets.png)

## Sound FX

The [sound pack](../lib/src/editor/sounds/sound_pack.dart) synthesizes 43 stereo cues locally. Impacts, Moves, Game, Comedy, Reactions and Voices use combinations of oscillators, filtered noise, envelopes and reverb. Crowd and voice cues are stylized synthetic sounds. No samples or network connection are required to generate the pack.

Choose **Impacts → Metal pipe falling** for a hollow clang followed by a series of quieter bounces. **Comedy → Fart reverb** pairs a short burst with a long stereo echo.

Choose **Edit video**, then **+ → Sound FX** above the filmstrip. Hover or focus a tile to listen. A short delay prevents a sweep across the library from firing every cue. Click a tile to place it on the recording. Moving the timeline strip preserves the chosen part of the sound. Trimming its left edge changes the source offset. The inspector waveform and **Start in sound** and **End in sound** controls edit the part of the sound that plays at the insertion point. The playhead line follows playback within that interval.

Volume ranges from 0 to 200%. The two fades are linear. **Lower original audio** controls how much the original audio is reduced while this cue plays. Recordings without audio don't show it. The deepest requested reduction wins during overlaps. Most sounds ramp in over 12 ms and out over 80 ms within the cue. Mute and zero volume disable both the sound and its attenuation. The reset button restores the mix without changing timing.

**Comedy → Censor beep** inserts a one-second tone. Drag either edge on the timeline or enter **Sound start** and **Sound end** to cover any part of the recording. The tone stays at 1 kHz without gaps as you extend it. Speed & Time edits keep it on the same footage: slow motion stretches the beep, a replay repeats it and a pause leaves it covering the resumed words. Its waveform shows the full interval, so it needs no **Start in sound** or **End in sound** settings. At the default 100% ducking, the original audio fades out over the 5 ms before the beep and fades back in over the 5 ms after it. Reduce **Lower original audio** to hear some of the recording under the tone.

Import MP3 or WAV files up to 16 MiB and 15 seconds each. The [library](../lib/src/editor/sounds/sound_library.dart) accepts up to 128 imports totaling five minutes. It keeps a decoded local copy under `%LOCALAPPDATA%\Pam Punk Studio\sounds`. Moving the original is safe. Reimporting the same bytes restores a missing sound. Export pauses for an unresolved audible sound inside the trim until you relink, mute or remove it.

The Imported view shows both limits. **Remove from library** moves the app's own sound cache to `sounds\archive` and returns the slot and duration to the library. Projects, undo history and presets still resolve that sound by content ID. Back up the entire sounds folder, including the archive. Reimport the same bytes to make a sound visible again. The archive can grow beyond the visible library quota. Removing a sticker likewise preserves its local artwork.

If an index or a cached sound cannot be read, built-in media remains available. Retry after restoring folder access or repairing the file. Open newer library formats in a compatible version of the editor.

## Fun Presets

The [18 Studio recipes](../lib/src/editor/fun/fun_preset.dart) include Bruh, Critical Hit, WTF?!, Mission Failed, Sus, Gigachad, Emotional Damage, Victory, Record Scratch, Plot Twist, Tiny Win, Nope, Panic Mode, Clutch, Error 404, One More Try, Awkward Silence and Pam Approved.

The [Time tab](speed-and-time.md) adds 16 recipes. These combine a speed change, freeze, reverse or repetition with editable titles, effects, stickers and sounds. Each tile shows the input and output lengths.

Choose **+ → Fun Presets** and click a tile to insert the group and preview it. Click **Undo** above the filmstrip once to remove the entire preset. To revisit a reaction, select the group on the timeline and choose **Group → Edit group**. **Group start** moves the members together. Choose a member to open its editor. **Group → Ungroup** leaves the individual layers in place, and the clip looks and sounds the same.

**Create preset** can save individual layers or a combination from the current project. Choose a name of up to 40 characters. The earliest selected start becomes time zero. Relative offsets, trims and individual settings are preserved. The [library](../lib/src/editor/fun/fun_library.dart) keeps custom recipes in `%LOCALAPPDATA%\Pam Punk Studio\fun\library.json`. A saved preset references local sound and sticker assets. Layers that follow the footage next to a time edit are saved where they play, one layer per play, so the inserted preset plays the same way. Saved recipes containing time edits use library version 2, or version 3 when they also contain a Pause or a layer timed on the video. A recipe with hidden text or stickers also uses version 3. Older versions refuse a library they cannot read and leave it unchanged.

When you insert a preset, the editor [saves its layers and group settings](../README.md#save-and-reopen-an-edit) in the SQLite catalog. Deleting the recipe leaves those layers intact.

## Playback and export

The timeline speaker toggles **Mute original audio in preview and export** for the entire recording. Added sounds remain audible. With no audible cues in the trim, the encoder omits the audio stream. The project saves this setting even when it has no layers, and **Undo** and **Redo** include it.

Changes to cue volume, ducking, fades and timing update the active mixer. The worker reuses registered samples while the recording continues playing. If the preview is muted, raise the preview volume to audition sounds. After reconnecting a device, retry playback or focus the tile again.

- A [shared mixer](../lib/src/media/audio_mix.dart) works in stereo at 48 kHz. It evaluates each cue at its source position, sums overlapping layers in floating point and soft-limits high peaks. The [audio worker](../lib/src/editor/time/live_audio_worker.dart) mixes the source and cues outside the Flutter UI isolate, monitors the playback position reported by Windows and feeds a [queue of three 20 ms buffers](../lib/src/platform/windows/windows_pcm_output.dart). Ducking attenuates the recording independently of the volume slider. A missing audio device leaves video playback available.
- [Ordinary playback](../lib/src/editor/time/linear_pcm.dart) uses one continuous FFmpeg pipe with a bounded stereo buffer. FFmpeg's `atempo` filter preserves the original track's pitch at all five monitoring speeds. A seek or rate change restarts the pipe at the new position. A muted gallery preview starts no audio decoder. [Time edits](speed-and-time.md) use cached pages for jumps and reverse passes. Changing the speed of a time edit intentionally changes the pitch of the recording. Monitoring speed resamples added sound effects.
- The [encoder](../lib/src/media/video_engine.dart) reuses one temporary PCM mix for all attempts. Its logical size is 192,000 bytes per second up to the last active cue in the selection. Silence after the last cue is padded by FFmpeg. If ducking is active on a recording with audio, a second file carries a 1 kHz gain envelope at 4,000 bytes per second. FFmpeg resamples the envelope, applies it to the original track, mixes in the stereo cues, limits peaks and encodes AAC. A silent input with audible cues gets an audio track in either profile.
- [The Windows build](../windows/ffmpeg/build-runtime.sh) includes the PCM encoder and muxer used by import, the raw audio demuxers and the audio filters used by export. Keep the bundled FFmpeg directory with the application.

## Verification

Run from the project root in PowerShell. The full FFmpeg on PATH creates fixtures and independently decodes the exported audio. The editor's own runtime handles imports and exports.

```powershell
flutter build windows --release
$runtime = 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe'
$generator = (Get-Command ffmpeg.exe).Source
flutter test --no-pub --dart-define=PAM_TEST_SOUND_EXPORT=true --dart-define=PAM_TEST_EFFECT_EXPORT=true --dart-define=PAM_TEST_CAPTION_EXPORT=true "--dart-define=SOUND_TEST_FFMPEG=$runtime" "--dart-define=SOUND_TEST_GENERATOR=$generator"
```

The [export tests](../test/sound_export_test.dart) measure frequencies and levels in decoded AAC. They exercise a two-pass encode with text, an originally silent clip trimmed inside a cue, and a hardware-selected encode. The [mix tests](../test/sound_mix_test.dart) cover sample boundaries, gain, fades, saturation, clock changes and both profiles. The [drawer tests](../test/sound_drawer_test.dart) cover hover, keyboard input, timing, the waveform cursor and grouped edits.

The Windows run on December 15, 2026 used NVENC for the fast path. The editor exported a six-second 360 × 640 video with 180 frames and stereo AAC at 48 kHz. Reopening the project restored 12 layers including five sound layers, alongside the custom preset. No audio output endpoint was available on the test host. The exported audio was reviewed separately. Physical speaker playback and end-to-end speaker latency still need verification on a machine with audio output.
