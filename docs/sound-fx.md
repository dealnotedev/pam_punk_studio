# Sound FX and Fun Presets

[Watch the demo](images/sound-demo.mp4) · [See the mixer](images/editor-sounds.png) · [Browse reactions](images/editor-presets.png)

## Sound FX

The [sound pack](../lib/src/editor/sounds/sound_pack.dart) synthesizes 40 stereo cues locally. Impacts, Moves, Game, Comedy, Reactions and Voices use combinations of oscillators, filtered noise, envelopes and short reflections. Crowd and voice cues are stylized synthetic sounds. No samples or network connection are required to generate the pack.

Hover or focus a tile to listen. A short delay prevents a sweep across the panel from firing every cue. Click a tile to place it on the recording. Moving the timeline strip preserves the chosen part of the sound. Trimming its left edge changes the source offset. The inspector waveform and **Source in** and **Source out** controls edit the part of the sound that plays at the insertion point. The playhead line follows playback within that interval.

Volume ranges from 0 to 200%. The two fades are linear. **Ducking** controls how much the original audio is reduced while this cue plays. The deepest requested reduction wins during overlaps. It ramps in over 12 ms and out over 80 ms within the cue. Mute and zero volume disable both the sound and its attenuation. The reset button restores the mix without changing timing.

Import MP3 or WAV files up to 16 MiB and 15 seconds each. The [library](../lib/src/editor/sounds/sound_library.dart) accepts up to 128 imports totaling five minutes. It keeps a decoded local copy under `%LOCALAPPDATA%\Pam Punk Studio\sounds`. Moving the original is safe. Reimporting the same bytes restores a missing sound. Export pauses for an unresolved audible sound inside the trim until you relink, mute or remove it.

## Fun Presets

The [18 Studio recipes](../lib/src/editor/fun/fun_preset.dart) include Bruh, Critical Hit, WTF?!, Mission Failed, Sus, Gigachad, Emotional Damage, Victory, Record Scratch, Plot Twist, Tiny Win, Nope, Panic Mode, Clutch, Error 404, One More Try, Awkward Silence and Pam Approved.

The [Time tab](speed-and-time.md) adds 16 recipes. These combine a speed change, freeze, reverse or repetition with editable titles, effects, stickers and sounds. Each tile shows the input and output lengths.

An insertion adds a collection of editable layers in one history step and previews the interval. In **Fun Presets**, use the group selector to revisit a reaction. **Group start** moves the members together. Choose a member to open its editor. **Ungroup** leaves the individual layers in place. Removing a group and undoing the removal each take one action.

**Create preset** can save individual layers or a combination from the current project. Choose a name of up to 40 characters. The earliest selected start becomes time zero. Relative offsets, trims and individual settings are preserved. The [library](../lib/src/editor/fun/fun_library.dart) keeps custom recipes in `%LOCALAPPDATA%\Pam Punk Studio\fun\library.json`. A saved preset references local sound and sticker assets. Deleting a recipe has no effect on existing clips. Sound or group metadata requires project version 4. Time edits use version 5. Saved recipes containing time edits use library version 2. Earlier project versions remain readable.

## Playback and export

- A [shared mixer](../lib/src/media/audio_mix.dart) works in stereo at 48 kHz. It evaluates each cue at its source position, sums overlapping layers in floating point and soft-limits high peaks. The [preview](../lib/src/editor/sounds/sound_preview.dart) uses a small [Windows output queue](../lib/src/platform/windows/windows_pcm_output.dart) with three 20 ms buffers. Seeking and changing speed resynchronize the cursor. Speed changes resample the effects, so pitch changes too. The preview uses mpv's relative gain for ducking and leaves the volume setting untouched.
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
