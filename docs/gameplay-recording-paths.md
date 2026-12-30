# Where to find gameplay recordings on Windows

## Sources the gallery checks

Pam Punk Studio reads NVIDIA and OBS settings, asks Windows for the current Xbox Game Bar capture folder, and checks the default folders for AMD ReLive, Outplayed, Medal, and GeForce NOW. It also checks `%LOCALAPPDATA%\Temp\Highlights` and `%TEMP%\Highlights` for NVIDIA Highlights. Manually added folders are saved between launches. [Source discovery](../lib/src/platform/windows/gameplay_recording_sources.dart) · [Folder scanning and persistence](../lib/src/gallery/gameplay_recording_library.dart)

## Where to find custom recording paths

### NVIDIA App and GeForce Experience

In the tested NVIDIA App 11.0.9.585 installation, `%LOCALAPPDATA%\NVIDIA Corporation\NVIDIA Overlay\GallerySettings.json` stores two string fields in the `settings` object. NVIDIA documents the save location and the temporary folder for Instant Replay. The field names and values below were verified in the local file. [NVIDIA Overlay settings](https://www.nvidia.com/en-us/geforce/news/gfecnt/202411/nvidia-app-download-and-features/) · [NVIDIA App 11.0.2 release notes](https://www.nvidia.com/en-us/software/nvidia-app/release-highlights/#:~:text=Instant%20Replay%20temporary%20recordings)

| JSON field | Purpose | Local verification |
| --- | --- | --- |
| `settings.currentDirectoryV2` | NVIDIA Gallery root for saved recordings and clips | `%USERPROFILE%\Videos\NVIDIA` contains MP4 files in per-game subfolders |
| `settings.tempDirectory` | Temporary files root | `%USERPROFILE%\AppData\Local\Temp` contains MP4 files in the `Highlights` subfolder |

Under `HKCU\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS`, the values `DefaultPathW` and `TempFilePath` match `currentDirectoryV2` and `tempDirectory`, respectively, on the tested installation. Both values have the `REG_BINARY` type and are read as null-terminated UTF-16LE strings. These names have also been observed in GeForce Experience. For NVIDIA App, use the JSON file as the primary source and the registry as a fallback. When the paths differ, keep both existing folders because older recordings may remain in the previous location. [GeForce Experience observation](https://jp.finalfantasyxiv.com/lodestone/character/1642210/blog/1092511/)

For the **NVIDIA Highlights** shortcut, check `<tempDirectory>\Highlights` and the default paths listed above. NVIDIA documents `%TEMP%\Highlights` as the temporary location for GeForce Experience highlights. Clips were also found in the `Highlights` subfolder of the tested NVIDIA App installation. A custom temporary folder still needs verification. Read the **NVIDIA Gallery** folder from `currentDirectoryV2` or `DefaultPathW`. If both settings are absent, use `Videos\NVIDIA` as a fallback when it exists. Under the `Temp` folder, search only the `Highlights` subfolder. [GeForce Experience Highlights guide](https://www.nvidia.com/en-us/geforce/news/playerunknowns-battlegrounds-pubg-shadowplay-highlights-guide/)

#### Hunt: Showdown event badges

The gallery reads the event immediately before `.DVR` in a Hunt: Showdown or Hunt: Showdown 1896 filename. For example, `Hunt  Showdown 2026.12.04 - 16.41.11.01.Hunter killed.DVR.mp4` gets a **KILL** badge. Unknown events get no badge.

The [event parser](../lib/src/gallery/highlight_event.dart) recognizes **KILL** and **DEATH** in English, French, German, Polish, Portuguese, Russian, Simplified Chinese, Spanish and Turkish. Clips in different languages can share a folder. The labels come from the `HUNTER_KILLED` and `PLAYER_DOWNED` entries in `%LOCALAPPDATA%\NVIDIA Corporation\NVIDIA Overlay\Highlights\hunt_showdown\config.json`. The parser includes these labels so it also works on computers without NVIDIA Overlay.

### OBS Studio

For a standard installation, read `%APPDATA%\obs-studio\basic\profiles\*\basic.ini`. The path for each profile depends on its recording settings. [Path selection in the OBS source code](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/widgets/OBSBasic_OutputHandler.cpp#L86-L125) · [Default settings](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/widgets/OBSBasic.cpp)

| Profile mode | Path field |
| --- | --- |
| `[Output] Mode=Simple` | `[SimpleOutput] FilePath` |
| `[Output] Mode=Advanced` and `[AdvOut] RecType=Standard` | `[AdvOut] RecFilePath` |
| `[Output] Mode=Advanced` and `[AdvOut] RecType=FFmpeg` with `[AdvOut] FFOutputToFile=true` | `[AdvOut] FFFilePath` |

OBS defaults to Simple mode and the Windows Videos known folder. When FFmpeg outputs to a URL, the local `FFFilePath` field is inactive. Both profiles checked on this PC use Simple mode and point to the same Windows Videos folder. The INI file stores backslashes using OBS's escaping rules. [Videos folder in the OBS source code](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/utility/platform-windows.cpp#L56-L63) · [Configuration file format](https://github.com/obsproject/obs-studio/blob/33.0.1/libobs/util/config-file.c#L114-L151)

Replay Buffer saves clips to the recording folder in Simple and Advanced Standard modes. Folders for inactive modes may hold older recordings, and some of these fields are prefilled with defaults. Include an inactive path as an additional candidate if it differs from the active path and contains videos. [Replay Buffer in Simple mode](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/utility/SimpleOutput.cpp#L763-L795) · [Replay Buffer in Advanced Standard mode](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/utility/AdvancedOutput.cpp#L303-L388)

A portable installation stores profiles under `<OBS root>\config\obs-studio\basic\profiles`. In standard mode, OBS 33.0.1 also reads `[Locations] Profiles` from `%APPDATA%\obs-studio\global.ini`. If the configured root exists, the profiles are stored in its `obs-studio\basic\profiles` subfolder. [Portable Mode](https://obsproject.com/kb/portable-mode) · [Profile root selection](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/OBSApp.cpp#L523-L584) · [Path relative to the root](https://github.com/obsproject/obs-studio/blob/33.0.1/frontend/widgets/OBSBasic_Profiles.cpp#L30-L33)

### Xbox Game Bar

Query Windows for the current capture folder using `SHGetKnownFolderPath(FOLDERID_AppCaptures)` with GUID `{EDC0FE71-98D8-4F4A-B920-C8DC133CB165}`. Calling with flags set to `0` respects folder redirection. On the tested PC, this returned the existing `%USERPROFILE%\Videos\Captures` folder. The default location is the `Captures` subfolder of the Windows Videos known folder. [Xbox Game Bar recordings](https://support.microsoft.com/en-us/accessibility/windows/use-a-screen-reader-to-record-your-screen-with-xbox-game-bar) · [Windows Shell API](https://learn.microsoft.com/en-us/windows/win32/api/shlobj_core/nf-shlobj_core-shgetknownfolderpath) · [GUID in the Windows SDK](https://github.com/microsoft/win32metadata/blob/main/generation/WinSDK/RecompiledIdlHeaders/um/KnownFolders.h#L1643-L1644)

### Steam Game Recording

Set the background recording path under **Steam → Settings → Game Recording**. On the tested PC, the Steam client root was available from the `InstallPath` value under `HKLM\SOFTWARE\WOW6432Node\Valve\Steam`. The `<Steam>\userdata\<id>\gamerecordings` folder contains timeline data. The installed client's interface contained the names `gamerecording_background_path` and `gamerecording_export_directory`. Where Steam saves these values after a custom path is selected still needs verification. Neither name appeared in the checked `config.vdf` and `localconfig.vdf` files. Valve stores the original recordings alongside the timeline. Exporting a clip creates a standard MP4 in the chosen folder. The gallery needs the export path or a manually added folder. [Steam Game Recording FAQ](https://help.steampowered.com/en/faqs/view/23B7-49AD-4A28-9590)

## Other capture software

- **AMD Software: Adrenalin / ReLive.** `Record & Stream Settings → Media Save Location` sets the folder for recordings and saved Instant Replay clips. The documented default is `%USERPROFILE%\Videos\Radeon ReLive`. Adrenalin 22.11.1 has been observed using the `CaptureFileOutput` value under `HKCU\Software\AMD\DVR`. Reading this value in newer versions still needs verification. [AMD](https://www.amd.com/en/resources/support-articles/faqs/DH3-023.html) · [Registry setting observed in 22.11.1](https://www.reddit.com/r/AMDHelp/comments/z3rfvj/amd_adrenalin_software_crashes_forced_closesudden/)
- **Outplayed.** The folder configured under **Settings → Storage → Media folder** is created after the first recording. The default path is `%USERPROFILE%\Videos\Overwolf\Outplayed`. The local configuration field for a custom folder still needs verification. [Overwolf](https://support.overwolf.com/support/solutions/articles/9000284659-how-to-use-outplayed#How-to-set-up-the-Media-folder)
- **Medal.** Set the path under **Settings → PC Storage → Capture Folder Location**. The documentation shows `C:\Medal` with a `Clips` subfolder. A support representative identified `%APPDATA%\Medal\store\settings.json` as the settings file. The capture folder key still needs verification. [Medal Support](https://support.medal.tv/support/solutions/articles/48001275457) · [Support reply about the settings file](https://www.reddit.com/r/MedalTV/comments/1p0lw8w/problems_recording_hollow_knight/)
- **GeForce NOW.** The default Windows path is `%USERPROFILE%\Videos\NVIDIA\GeForce NOW\<game>`. Some installations have been observed using `%LOCALAPPDATA%\NVIDIA Corporation\GeForceNOW\Share\GallerySettings.json` with a `settings.currentDirectoryV2` field. Reading this field still needs verification on an installed GeForce NOW client. [NVIDIA Support](https://nvidia.custhelp.com/app/answers/detail/a_id/4816) · [Settings file observation](https://www.reddit.com/r/GeForceNOW/comments/187qqfd/changing_gallery_storage_location/)
- **SteelSeries Moments.** The path appears under **GG → Settings → Moments → Clip Settings → Storage Location**. SteelSeries recommends exporting clips to view them outside the app. The local configuration field for a gallery shortcut still needs verification. [SteelSeries Support](https://support.steelseries.com/hc/en-us/articles/24542109368973-Getting-to-know-Moments)

## How recordings appear in the gallery

At launch, Studio scans recording folders and assigns each file to the nearest source folder. The scan skips the export folder and its subfolders. **All recordings** and **New recordings** group clips by file creation date, newest first. **Sources** lists folders by their most recent recording, followed by empty folders you added. Click a folder's video count to open it in File Explorer. **Exports** lists completed MP4, MP3 and WAV files directly inside the export folder. [Scanning](../lib/src/gallery/gameplay_recording_library.dart) · [Sorting and grouping](../lib/src/gallery/recording_groups.dart) · [Gallery](../lib/src/gallery/highlights_gallery.dart)
