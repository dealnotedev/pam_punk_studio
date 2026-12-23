# Resizing time edits without moving the ruler

**Slow Motion, Speed Up and Speed Ramp**

Keep the same number of pixels per output second and the same leftmost timestamp through pointer release. Let the footage and affected layers move as the edit changes. The only automatic horizontal movement during the drag should be deliberate edge scrolling. Keep **Fit selection** and **Show full recording** as explicit ways to reframe.

The [measurement fixture](../tools/studio_lab/timeline/resize_test.dart) exercises the real editor widgets. The baseline below is revision `e1b0a7a`. The editor now preserves the visible window through release. See [the speed range controls](speed-and-time.md#adjust-a-speed-range).

## Baseline measurements

### 1. A stationary mouse can change the result

Start with a 12 s recording. Apply Speed Up 2× to source seconds 2–4. The timeline now spans 11 s. Drag the right handle from output 3 s toward 10.9 s and hold it near the right border. The source limit is reached when the output ends at 7 s.

| Elapsed after moving | 0 ms | 16 ms | 32 ms | 48 ms | 64 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Window start, seconds | 0 | −4 | 0 | −4 | 0 |
| Handle center, logical px | 872.14 | 1242.99 | 872.14 | 1242.99 | 872.14 |
| Trial handle center, logical px | 872.14 | 872.14 | 872.14 | 872.14 | 872.14 |

**The oscillation is 370.85 px.** Releasing after 9 timer ticks produced 7.1 s. Releasing after 10 produced 7.0 s with the same pointer coordinates, a difference of three frames at 30 fps. The trial returned 7.0 s both times. The distance from the pointer at the media limit is intentional. The edge should stop and report the limit.

[Auto-pan](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/text/caption_timeline.dart#L696-L745) starts within 24 px and ticks every 16 ms. [TimelineWindow.pan](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/timeline_window.dart#L31-L38) passes a minimum of zero and a maximum of `duration − span` to [clampTimelinePosition](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/timeline_position.dart#L30-L34). The visible span stays at 11 s while the media shrinks to 7 s. With a maximum of −4 s, each small rightward step hits alternating branches of that clamp. [Pointer-up](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/text/caption_timeline.dart#L1555-L1561) evaluates the pointer again against the last window. These negative window coordinates occur on a full cut starting at zero. Negative *labels* in a real pre-cut margin are valid and independent.

### 2. A second movement starts on release

The [shared viewport](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/editing_timeline.dart#L96-L103) falls back to the full current duration when no manual view exists. [While dragging](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/editing_timeline.dart#L283-L298) it preserves the old span. [On release](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/editing_timeline.dart#L318-L334) it drops that window. A full view immediately refits. A zoomed view can slide left or refit if it no longer fits. The [tick interval](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/timeline_window.dart#L54-L82) can switch as well. In one sample, changing 11.5 s to 12 s doubled the tick interval from 1 s to 2 s.

Measured on a 1280 × 620 surface, 1046 logical px of usable track, at 30 fps. Unless noted, source seconds 3–5 of a 12 s recording were selected. Positive values indicate movement to the right. The last two columns measure the center of the same handle immediately before and after release.

| Case | Pointer move | Visible seconds before → after | Baseline jump | Trial jump |
| --- | ---: | --- | ---: | ---: |
| 0.5× right | +104.60 px | 0–14 → 0–14.7 | −29.89 px | 0 px |
| 0.5× left | +104.60 px | 0–14 → 0–12.6 | +36.53 px | 0 px |
| 2× right | +95.09 px | 0–11 → 0–10 | +47.55 px | 0 px |
| 4× right | +99.62 px | 0–10.5 → 0–7.5 | +179.31 px | 0 px |
| Ramp 0.5× → 2× | +90.17 px | 0–11.6 → 0–11.35 | +11.12 px | 0 px |
| 0.5× zoomed near start | +130.75 px | 0–11.2 → 0–11.2 | 0 px | 0 px |
| 2× zoomed at end | +118.86 px | 2.2–11 → 1.2–10 | +118.86 px | 0 px |
| 4× zoomed at end | +124.52 px | 2.1–10.5 → 0–7.5 | +328.74 px | 0 px |
| Reverse control | +87.17 px | 0–12 → 0–12 | 0 px | 0 px |

In these cases the handle tracked the pointer to within 0.01 px before release. Moving the playhead from 0 to 2 s or immediately echoing seek requests into the displayed clock left the first result unchanged. This isolates the release jump from playback latency. An asynchronous player can still trigger a separate [follow callback](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/editing_timeline.dart#L136-L154).

### 3. The snap guide can promise a false join

With an edit on source seconds 2–4 and a Reverse at 5–6, the next layer moves during a trim. At 0.5×, moving the right edge from output 6 to 7 s displayed **Snapped to Reverse** while the neighbor was at 7.5 s. At 2×, true contact at 3.5 s produced no guide. The old [targets](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/text/caption_timeline.dart#L837-L860) are sampled on pointer-down. The [confirmation](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/text/caption_timeline.dart#L456-L470) compares the selected edge with that old timestamp.

The trial uses the adjacent reservation in recording time. It projects the bar ending at the neighbor’s source start through [editBarLength](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/time/time_map.dart#L614-L624). Contact occurs at 8 s for 0.5× and 3.5 s for 2×. The false guide disappeared and both exact contacts showed the correct guide. The implementation checks layer IDs and resulting spans for other targets. Keep the original playhead as a reference so the preview cannot snap to itself.

## How much movement is legitimate?

Inside the cut, the bar’s gesture changes the **range of source frames** at the chosen speed. Let `r` be playback speed and `d` the signed distance moved on the output ruler in seconds. The [end handle](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/text/layer_timing.dart#L123-L165) consumes `r × d` extra source seconds. Total duration changes by `(1 − r) × d`. For 4×, extending the bar by 1 s takes 4 s of source and shortens the project by 3 s. The footage following the edit moves earlier even with a stationary ruler.

For the left handle, moving right by `d` changes total duration by `(1 − 1/r) × d`. At 0.125×, each pixel of left-edge movement moves the opposite edge seven pixels left. That makes the original edge and the signed change especially useful references. For a [linear output-time ramp](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/time/time_edit.dart#L108-L141), use the mean of both speeds. Margins outside the cut run at 1×. Neighbor limits, frame rounding and bypassed edits require the actual map. Preserve the existing [ripple behavior](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/text/output_ripple.dart) and preview/export clock.

## Interaction options

| Behavior after release | Can immediately grab the same edge again? | Shows the whole recording? | Trade-off |
| --- | --- | --- | --- |
| Always refit, including an animated refit | Usually no | Yes | Animation delays the next accurate grab and still replaces tick positions. |
| Keep scale but shift the view to fill all available space | Only away from the end | Sometimes | The zoomed 2× test still jumps 118.86 px. |
| Freeze the original picture of all tracks until release | Only with a separate viewport policy | Depends on the policy | Hides the effect on subsequent footage and postpones the discontinuity. |
| **Keep scale and last intentional view, show the real media end** | **Yes, within limits** | **On command** | A shortened recording leaves empty space. A longer one can extend beyond the right edge. |

### Interaction design

1. **Grab.** Freeze the shared ruler origin, seconds per pixel, grip offset, snap identities and edit baseline. Keep an unobtrusive reference line at the original edge. Continue seeking to the frame being edited.
2. **Move.** Track the pointer on that ruler. Show actual duration and signed change near the edge. For the 4× example, the range lasts **1.5 s** and the video delta is **−3 s**. Make a hard stop distinct from a snap, for example **End of recording** or **Next time edit**. Keep Alt and frame precision consistent with the existing [snap rules](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/text/caption_timeline.dart#L430-L451).
3. **Approach an edge.** Permit same-scale scrolling toward reachable footage. Bound the legal scroll interval before applying a delta. A rightward request must never pan left. Stop at the physical or neighbor limit. A fast pass through the 24 px zone should leave the window alone. The first trial still varied by 14 px near the old end because snap targets went stale.
4. **Release.** Keep the last intentional view, including any real auto-pan. Keep the last visible edit for a stationary pointer. Preserve one undo entry. Esc restores the original edit and view. Do not move the ruler to follow the edit’s own seek. Ordinary playback and explicit navigation should retain their own follow behavior.
5. **Reframe.** Keep the current [Fit selection and Show full recording controls](https://github.com/dealnotedev/pam_punk_studio/blob/e1b0a7a71e94aede4a51a48b2add817fd93b4fa2/lib/src/editor/editing_timeline.dart#L840-L865). If duration grows, indicate the offscreen content in the overview. If it shrinks, stop the filmstrip at the real end and leave a muted non-interactive area to the right. Keep the actual excluded recording margins distinct from this area. No extra preference is needed.

## What other editors document

- **Speed and source range.** Final Cut Pro gives a speed segment two controls. Its retiming handle changes playback speed. Source Frame Edit moves the segment’s last source frame and shows that frame in the viewer throughout the drag. [Apple, Create variable speed effects](https://support.apple.com/guide/final-cut-pro/ver95783cbbc/mac)
- **Trim feedback.** During a clip trim, Final Cut Pro displays the new duration and how far the edge has moved. The pointer identifies the affected side of the cut, and the edge turns red at the media limit. [Apple, Extend or shorten clips](https://support.apple.com/guide/final-cut-pro/ver9847ec25/mac)
- **Ripple.** Premiere’s Live Ripple Edit moves later clips and updates sequence duration during the drag. A separate setting determines whether sequence markers keep their original timestamps or move with the edit. [Adobe, Perform ripple edits](https://helpx.adobe.com/premiere/desktop/edit-projects/trim-clips/perform-ripple-edits.html)
- **Zoom and scroll.** Kdenlive offers controls to zoom around the playhead and fit the project in the timeline. [Kdenlive, Status Bar](https://docs.kdenlive.org/en/cutting_and_assembling/editing.html#status-bar) Final Cut Pro offers manual scrolling and an optional playback mode that keeps the playhead centered while the timeline moves underneath it. [Apple, Scroll in the timeline](https://support.apple.com/en-mt/guide/final-cut-pro/ver4ca732c0e/mac)
- **Space after the edit.** Final Cut Pro explicitly describes a zoom level at which the project occupies only the left side of the timeline and provides a command to fit it horizontally. [Apple, Zoom to fit](https://support.apple.com/en-bh/guide/final-cut-pro/ver4e2edcc/mac)

These sources support separate controls for range, ripple, navigation and feedback. They do not specify the exact pointer-up behavior measured above. The proposed policy comes from Studio’s own measurements.

## Experiment and limits

The baseline completed all 20 measurement cases. **2 of 20** met the proposed strict checks. The trial preserved the last window and bounded panning. That removed the release movement, while a false neighbor snap remained. Projecting the adjacent source boundary fixed the snap cases. **20 of 20** then passed, including a clean replay of the patch. Another **201 existing tests** passed in an isolated copy across editing timeline actions, caption tracks, clip gestures, trim, keyboard, window and thumbnails. These are targeted widget and model tests. No participants, real decoder or live Windows playback were involved.

## Implementation and verification

The [shared viewport](../lib/src/editor/editing_timeline.dart) distinguishes a speed handle from a pause or a normal trim. It retains the original view during the gesture and commits the last intentional pan with the edit. Keyboard nudges and screen reader actions use the same policy. The [handle logic](../lib/src/editor/text/caption_timeline.dart) waits six 16 ms ticks inside the edge zone before it pans a speed handle. Moving beyond the track skips the delay. A stationary release keeps the last previewed edit. The [range readout](../lib/src/editor/text/layer_tracks.dart) distinguishes a real snap from reaching a hard limit.

In the trial, sampling 12 tiles beyond the new end of the 4× example produced three invalid timestamps, or four in the zoomed view. The [thumbnail loader](../lib/src/media/timeline_thumbnails.dart#L60-L76) rejects an entire request containing one out-of-range sample. [ClipTimeline](../lib/src/editor/clip_timeline.dart) now clips requests and painting to the visible media, including any real trim margins. The empty remainder cannot start a scrub.

All 20 cases on the updated editor measured **0.00 logical px** of handle movement on release. The two stationary holds at the recording limit both produced 7.0 s. Every sampled frame was within the recording.

Run the measurement fixture with the strict assertions enabled. The traces use logical pixels. A negative displacement indicates movement to the left. The checks allow up to 1 px of release displacement and reject negative window starts, extra edits on release, spurious joins and invalid thumbnail positions.

```powershell
flutter test --no-pub -r expanded --dart-define=CHECK_RESIZE_STABILITY=true tools/studio_lab/timeline/resize_test.dart
```

For a manual check, repeat a small trim several times near the right edge on both a narrow and wide timeline. Try a touch drag, a keyboard nudge, Escape during auto-pan, undo and redo. Confirm you can grab the same handle again, identify the new recording end and recover the full view with one click.
