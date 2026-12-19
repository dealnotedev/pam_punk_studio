# Pam Punk Studio UI components

The editor and standalone updater share themes, Chakra Petch Studio fonts and widgets through [`pam_punk_ui`](../packages/pam_punk_ui/lib/pam_punk_ui.dart). The editor's [app/ui](../lib/src/app/ui/) directory re-exports these widgets and contains editor controls. Keep feature-specific widgets with their feature.

## Shared controls

| Need | Use |
| --- | --- |
| Color, type and surfaces | [`Themes` and `ThemeExt`](../packages/pam_punk_ui/lib/src/themes.dart) provide light and dark themes, text colors, surfaces, accent colors and `cardDecoration`. Read them through `Theme.of(context)`. |
| Icons | [`PunkIcon` and `PunkGlyph`](../packages/pam_punk_icons/lib/pam_punk_icons.dart) provide the app's original icon set. Draw new glyphs by hand in the same package with the shared canvas helpers. |
| Actions | [`CustomButton`](../packages/pam_punk_ui/lib/src/buttons.dart) supports icons and loading states. Pair `outlined` with `primary` for matching beveled buttons. Use `secondary` for compact actions and [`RippleIcon`](../lib/src/app/ui/ripple_icon.dart) for icon-only actions. |
| Menus | Use [`PunkMenu`](../lib/src/app/ui/menu.dart) for actions and `PunkMenu.choice` for a single selection. Both support inline, button, and custom triggers. See [Menu examples](#menu-examples). |
| Text entry | Use [`PunkTextField`](../lib/src/app/ui/punk_text_field.dart) for a labeled field with an optional live counter. Specialized fields such as [timecodes](../lib/src/editor/timeline_timecodes.dart) can keep their keyboard handling and inherit [`PunkInputBorder`](../packages/pam_punk_ui/lib/src/punk_input_border.dart) through the theme's `inputDecorationTheme`. |
| Emoji input | Wrap the field with [`PunkEmojiPicker`](../lib/src/app/ui/punk_emoji_picker.dart) and place its button in `PunkTextField.labelAction`. Share the field's focus node and use `PunkEmojiPicker.fontFamily` as a font fallback. [`TikTokPostForm`](../lib/src/tiktok/post_form.dart) shows how to replace the selection, update the draft and record recent picks. |
| Independent settings | [`PunkCheckbox` and `PunkSwitch`](../lib/src/app/ui/punk_toggle.dart) handle binary choices. Only the control responds to clicks and hover. Keep the label and surrounding row passive. Use `PunkCheckbox.iconOnly` with an accessible label when the timeline already displays the layer name. |
| Segmented choices | Use [`ExportToggle` and `ExportToggleOption`](../lib/src/export/export_toggle.dart) for the [export profile](../lib/src/export/export_drawer.dart), [export speed](../lib/src/export/export_speed_toggle.dart) and [timeline crop](../lib/src/editor/crop_controls.dart). For icon-only choices, set `compact: true` on each option. Keep its accessible label and supply a tooltip. |
| Dropdowns | Use [`PunkDropdown` and `PunkDropdownOption`](../lib/src/app/ui/punk_dropdown.dart) for a list of choices with icons and explanations for disabled options. [`TikTokPostForm`](../lib/src/tiktok/post_form.dart) leaves the audience empty until the creator chooses one. |

## Layout and feedback

| Need | Use |
| --- | --- |
| Spacing | Use `Gap` from `package:gap/gap.dart` for individual spaces between widgets. `const Gap(8)` adds 8 logical pixels horizontally in a `Row` and vertically in a `Column`. In a scrolling list, it follows the scroll direction. Use `Gap(distance)` for a computed distance. Keep `SizedBox` for sizing a child, reserving a fixed area or providing an empty placeholder. |
| Desktop frame | [`DesktopFrame` and `DesktopHeader`](../lib/src/app/desktop_header.dart) own the window controls, the theme button, Pam and the text-only [`StudioWordmark`](../packages/pam_punk_ui/lib/src/studio_wordmark.dart). [`TitleBarHover`](../packages/pam_punk_ui/lib/src/title_bar_hover.dart) makes Pam blink once on hover and respects reduced motion. Users can drag the window by Pam, the title or the clip filename in the editor. |
| Workspace panes | [`ClipWorkspace`](../lib/src/editor/clip_workspace.dart) lays out the gallery, editor and export drawer. [`WorkspaceToolbar` and `WorkspaceToolbarGroup`](../lib/src/app/ui/workspace_toolbar.dart) align their headers and bottom borders. |
| Video editing | [`ClipEditor`](../lib/src/editor/editor.dart) hides both side panels in `ClipWorkspace`. [`EditingWorkspace`](../lib/src/editor/editing_workspace.dart) fills the area below `DesktopHeader` and preserves the window size, position and maximized state. Use `DesktopFrame.editorOf` to show **Done** in the window title bar. It returns to the simple clip view, where **Export** opens the export drawer. **Esc** dismisses a tool before leaving the workspace. |
| Tool palettes | Use [`LayerDrawerFrame` and `LayerToolMode`](../lib/src/editor/text/caption_drawer.dart) with `insert` for the library and `inspect` for the selected layer’s settings. Use `LayerTileGrid` for responsive tile layouts. The workspace provides the draggable palette title bar, close button and timeline divider. |
| Export settings | [`ExportButton` and `ExportDrawer`](../lib/src/export/export_drawer.dart) open and present the panel. Group related controls in [`ExportCard`](../lib/src/export/export_card.dart). Use [`ExportPlanSummary`](../lib/src/export/export_plan_summary.dart) for encoding details. With three profiles, place the icons above the labels or stack the options at large text sizes. |
| Dialogs | Use [`confirmPunkAction` and `showPunkChoice`](../lib/src/app/ui/punk_dialog.dart) for confirmations and choices. Set `destructive: true` to highlight **Cancel**. Put the affected file, group or preset in a `PunkDialogItem`. Use `PunkDialog` for [forms](../lib/src/editor/group_actions.dart) and [scrollable pickers](../lib/src/gallery/missing_clip_search_dialog.dart). Actions stay visible and stack when labels need more space. |
| Progress | See [`showExportSheet`](../lib/src/export/export_result_sheet.dart) for the export dialog. [`EncodingEffect`](../lib/src/export/encoding_effect.dart) and the updater share [`PunkProgressBar`](../packages/pam_punk_ui/lib/src/punk_progress_bar.dart). Omit its value when progress is unknown. |
| Notices and errors | See [`UpdateNotice`](../lib/src/app/updates/update_notice.dart) for update messaging, [`localizedFailure`](../lib/src/app/ui/localized_failure.dart) for error text and [`Themes`](../packages/pam_punk_ui/lib/src/themes.dart) for snackbar styling. |

## Media and clips

| Need | Use |
| --- | --- |
| Playback | [`PreviewPlaybackControls` and `PreviewCopyFrameButton`](../lib/src/editor/preview_playback_controls.dart), [`PreviewSpeedControl`](../lib/src/editor/preview_speed_control.dart), [`PreviewSeekBar`](../lib/src/app/ui/preview_seek_bar.dart) and [`PreviewVolumeControl`](../lib/src/app/ui/preview_volume_control.dart). |
| Recording audio | [`SourceAudioButton`](../lib/src/editor/source_audio_button.dart) appears beside crop in the simple timeline and 8 logical pixels to the left of the playhead timecode in the layer editor. It controls the original audio in playback and export. Keep the preview volume independent. |
| Export preview | Use [`ExportMediaFrame`](../lib/src/export/export_media_frame.dart) during encoding and playback. Its 16:9 backdrop spans the dialog's content width and is capped at 44% of the window height. Center both the still and the video at the export aspect ratio. [`ExportPreview`](../lib/src/export/export_preview.dart) groups playback, time, seeking and volume in a beveled overlay. Keep the overlay visible when paused, hovered, focused or dragging. Place controls below small frames. Use `PreviewSeekBar(overlay: true)` for the diamond thumb and precise time hints. Gallery cards use the default seek bar. |
| Trimming | [`TimelineHeader`](../lib/src/editor/timeline_header.dart) shows the layer count and **Edit video** as one button when a clip has layers. Keep the simple timeline free of layer rows. In the simple editor, place [`TrimControls`](../lib/src/editor/trim_controls.dart) above [`ClipTimeline`](../lib/src/editor/clip_timeline.dart). In the layer editor, the **Precise trim** icon toggles the floating panel with the trim controls and [`TimelineTimecodes`](../lib/src/editor/timeline_timecodes.dart). Highlight the icon while the panel is open. Use the shared [timecode helpers](../lib/src/app/ui/timecode.dart) to format and parse timestamps. |
| Cropping | Place [`CropControls`](../lib/src/editor/crop_controls.dart) near the trim controls on both timelines and share one `CropController` for the open clip. Selecting a ratio applies it immediately. Selecting it again opens [`CropOverlay`](../lib/src/editor/crop_overlay.dart) for repositioning with center snapping. Keep all four timeline icons in place while repositioning. Clicking the selected ratio again applies the new position. **Esc** cancels repositioning and **Original** clears the crop. Use the same [`VideoCrop`](../lib/src/export/encoding_plan.dart) for the preview, copied frames and all export profiles. |
| Layer actions | [`EditingTimeline`](../lib/src/editor/editing_timeline.dart) places **+ Add layer**, **Undo** and **Redo** above the filmstrip. Show the menu chevron in wide layouts. Use **+** alone for the compact menu trigger. Show a separate count beside the trigger when layers exist. Use one `PunkMenu<EditorTool>` at every width for **Text**, **Stickers**, **Effects**, **Speed & Time**, **Sound FX** and **Fun Presets**. Keep the playhead timecode to the left of the filmstrip read-only. In narrow windows, place the crop controls above the timecode. |
| Layer timeline | Pin the filmstrip above a vertically scrolling [`CaptionTimeline`](../lib/src/editor/text/caption_timeline.dart). Align the filmstrip and layer rows using `CaptionTimeline.labelWidth` and `ClipTimeline.trackInset`. The row handles clicks on the icon, name and unused space to select a layer or group. Keep the icon and name together as one keyboard and screen reader target. The bar selects and the empty track seeks. Only the checkbox marks a layer for grouping. The **Edit layer** pencil opens its inspector. Reuse [`layerGlyph` and `layerName`](../lib/src/editor/text/layer_label.dart) for row labels. Show a name tooltip only when the label is truncated. |
| Timeline scale | Use the same [`TimelineWindow`](../lib/src/editor/timeline_window.dart) for the ruler, filmstrip, waveforms, trim and layer interactions. Show the edited sequence with dimmed margins for excluded footage. Hatch holds on the filmstrip. Put **Fit selection**, **Show full recording** and zoom below the playhead time or in a compact `PunkMenu` beside it. Keep the scale stable during a drag and show the current boundaries. Count fully excluded layers in the simple timeline and export drawer. |
| Groups | Keep the checked layer IDs in `EditingTimeline` separate from the active layer in [`CaptionController`](../lib/src/editor/text/caption_controller.dart). [`GroupActions`](../lib/src/editor/group_actions.dart) creates groups from two or more ungrouped layers and provides the menu for an existing group. [Group rows](../lib/src/editor/text/layer_tracks.dart) can collapse. Drag the group bar to move every member in one undoable gesture. |
| Text layers | **Text** inserts a layer immediately and opens [`CaptionDrawer`](../lib/src/editor/text/caption_drawer.dart) with the sample text selected. Fit [`CaptionOverlay`](../lib/src/editor/text/caption_overlay.dart) to the visible video rectangle. Use [`CaptionArt`](../lib/src/editor/text/caption_art.dart) for both preview and export so wrapping and motion agree. |
| Stickers | [`StickerBrowser`](../lib/src/editor/stickers/sticker_browser.dart) opens in the insertion palette. Stickers share [`CaptionInspector`](../lib/src/editor/text/caption_inspector.dart) and timing fields with text. [`StickerSource`](../lib/src/editor/stickers/sticker_source.dart) supplies artwork at the requested layer time. Keep sticker IDs stable across releases and use [`StickerLibrary`](../lib/src/editor/stickers/sticker_library.dart) to load imported artwork. |
| Effects and time edits | [`EffectDrawer`](../lib/src/editor/effects/effect_drawer.dart) and [`TimeDrawer`](../lib/src/editor/time/time_drawer.dart) reuse timing fields and layer history. Render the same [`EffectPreview`](../lib/src/editor/effects/effect_preview.dart) in the visible video rectangle and each hover tile. Place foreground artwork outside the filter. Keep the Bypass label passive and run thumbnail motion only on hover or focus with animations enabled. |
| Sound FX and Fun Presets | [`SoundDrawer`](../lib/src/editor/sounds/sound_drawer.dart) serves the sound and preset entries in **Add layer**. After insertion it shows [sound controls](../lib/src/editor/sounds/sound_inspector.dart) or [group editing](../lib/src/editor/sounds/fun_panel.dart). Draw normalized peaks with [`Waveform`](../lib/src/editor/sounds/waveform.dart). Stop auditions on exit or navigation. Keep mute and layer selection labels passive with accessible controls. |
| Ratings and tags | [`ClipRatingStar` and `clipRatingColor`](../lib/src/app/ui/clip_rating_star.dart), [`ClipRatingControl`](../lib/src/editor/clip_rating_control.dart), [`ClipTagChip`](../lib/src/app/ui/clip_tag_chip.dart) and [`ClipTagBar`](../lib/src/editor/clip_tag_bar.dart). |
| Gallery | [`GallerySectionHeader`](../lib/src/gallery/gallery_section_header.dart) aligns folders, rated clips, missing clips and filtered results with the video grid. Use [`ClipCoverBadge`](../lib/src/gallery/clip_cover_badge.dart), [`ClipRatingBadge`](../lib/src/gallery/clip_rating_badge.dart) and [`RatedClipSortToggle`](../lib/src/gallery/rated_clip_sort_toggle.dart) for badges and sorting. |
| Tag filters | [`ClipTagFilterBar`](../lib/src/gallery/clip_tag_filter_bar.dart) scrolls with the results. The title lists selected tags and opens [`ClipTagSearch`](../lib/src/gallery/clip_tag_search.dart). For multiple tags, compact headers use [`PunkMenu.choice`](../lib/src/app/ui/menu.dart) beside the clip count. Wide headers keep [`GalleryToggle`](../lib/src/gallery/gallery_toggle.dart) and **Clear all**. The compact picker includes **Clear all** when a filter is active. |
| Drag to recycle | Pair [`VideoRecycleSource` with `VideoRecycleArea`](../lib/src/app/ui/video_recycle_drag.dart) for clip recycling. |

## Encoding progress

[`EncodingEffect`](../lib/src/export/encoding_effect.dart) shuffles the puzzle, screen print and mosaic once per export. Each export starts with a random frame inside the trim. Both passes build the same cropped still. Each retry selects another frame and starts the next effect from zero. Only moving and placed puzzle pieces show the image and outlines. Keep the rest of the board solid until the pieces arrive.

Reserve the preview area as soon as the dialog opens and keep its size even if the still cannot be loaded. This keeps the progress bar and Cancel button in place.

Drive [`EncodingArtwork`](../lib/src/export/encoding_artwork.dart) with `EncodeProgress.attemptFraction`. Keep `overallFraction` for the estimated percentage, screen reader and progress bar. A retry that reuses the first pass builds the picture entirely during the output pass.

[`EncodingPuzzle`](../lib/src/export/encoding_puzzle.dart) uses progress to release whole pieces. Each piece finishes its movement in 320 ms, even between progress reports. Reduced motion places the pieces immediately.

## Menu examples

For a single choice, keep the value in the caller. The selected item supplies the trigger label, icon and check mark. Set `placeholder` when the value can be null or missing from the list. Opening the menu never commits a choice.

```dart
PunkMenu<bool>.choice(
  inline: true,
  value: matchAll,
  onSelected: onMatchAllChanged,
  items: [
    PunkMenuItem(value: true, label: l10n.clipTagMatchAll),
    PunkMenuItem(value: false, label: l10n.clipTagMatchAny),
  ],
)
```

For actions, give the trigger a `label` or an `icon` with a descriptive `tooltip`. An action can show its own `checked` state.

```dart
PunkMenu<String>(
  icon: PunkGlyph.movie,
  tooltip: 'Clip actions',
  onSelected: handleAction,
  items: [
    PunkMenuItem(value: 'loop', label: 'Loop', checked: looping),
    PunkMenuItem(
      value: 'copy',
      label: 'Copy frame',
      icon: PunkGlyph.copy,
      disabledReason: hasFrame ? null : 'Select a frame first',
    ),
  ],
)
```

- Use unique, non-null item values. A null `onSelected` or an empty list disables the trigger. Set `enabled: false` on an unavailable item or supply a `disabledReason` for a tooltip and screen reader hint.
- Set `menuConstraints` and `offset` to control sizing and placement. Use `onOpen` and `onClose` to observe visibility. A selection is delivered after closing.
- For a custom trigger, `triggerBuilder` receives the context, selected item, open flag and widget states. Return the visual content only. [`PunkDropdown`](../lib/src/app/ui/punk_dropdown.dart) uses it for an input field with a matching menu width.
- Enter, Space or an arrow key (Up or Down) opens the focused trigger. Up and Down move between available items. Enter or Space selects. Escape or an outside click dismisses the menu.
