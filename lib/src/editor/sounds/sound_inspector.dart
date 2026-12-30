import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/punk_toggle.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../text/caption.dart';
import '../text/caption_controller.dart';
import '../text/caption_timeline.dart';
import '../text/layer_slider.dart';
import '../timeline_position.dart';
import '../timeline_timecodes.dart';
import 'sound_source.dart';
import 'waveform.dart';

class SoundInspector extends StatelessWidget {
  const SoundInspector({
    super.key,
    required this.controller,
    required this.layer,
    required this.source,
    required this.position,
    this.positions,
    required this.onPreview,
    required this.onSeek,
  });
  final CaptionController controller;
  final Caption layer;
  final SoundSource? source;
  final Duration position;
  final Stream<Duration>? positions;
  final VoidCallback onPreview;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final length = layer.end - layer.start;
    final source = this.source;
    return Column(
      spacing: 6,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CaptionTimes(controller: controller, layer: layer, onSeek: onSeek),
        if (source == null)
          Text(
            l10n.soundMissing,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        _SourceTrim(
          layer: controller.timelineSpan(layer),
          controller: controller,
          peaks: source?.peaks,
          position: position,
          positions: positions,
          onSeek: onSeek,
        ),
        const PunkDivider(height: 10),
        LayerSlider(
          controller: controller,
          label: l10n.soundGain,
          value: layer.gain * 100,
          max: 200,
          suffix: '%',
          onChanged: (v) => controller.update(layer.copyWith(gain: v / 100)),
        ),
        if (length.inMilliseconds > 0)
          for (final fadeIn in [true, false])
            LayerSlider(
              controller: controller,
              label: fadeIn ? l10n.soundFadeIn : l10n.soundFadeOut,
              value: (fadeIn ? layer.fadeIn : layer.fadeOut).inMilliseconds
                  .toDouble(),
              max: length.inMilliseconds.toDouble(),
              suffix: ' ms',
              onChanged: (v) {
                final fade = Duration(milliseconds: v.toInt());
                controller.update(
                  fadeIn
                      ? layer.copyWith(fadeIn: fade)
                      : layer.copyWith(fadeOut: fade),
                );
              },
            ),
        // Ducking lowers only the recording's own audio.
        if (controller.source?.hasAudio != false) ...[
          LayerSlider(
            controller: controller,
            label: l10n.soundDuck,
            value: layer.duck * 100,
            suffix: '%',
            onChanged: (v) => controller.update(layer.copyWith(duck: v / 100)),
          ),
          Text(
            l10n.soundDuckHint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.textColorSecondary,
            ),
          ),
        ],
        PunkSwitch(
          dense: true,
          label: l10n.soundMute,
          value: layer.muted,
          onChanged: (value) => controller.update(layer.copyWith(muted: value)),
        ),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final compact =
                      box.maxWidth <
                      MediaQuery.textScalerOf(context).scale(145);
                  return CustomButton(
                    text: l10n.soundPreview,
                    prefixIcon: compact ? null : PunkGlyph.play,
                    style: CustomButtonStyle.primary,
                    padding: compact
                        ? const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 10,
                          )
                        : null,
                    onTap: source == null ? null : onPreview,
                  );
                },
              ),
            ),
            RippleIcon(
              tooltip: l10n.soundReset,
              size: 18,
              padding: 10,
              background: theme.inputBackground,
              borderRadius: BorderRadius.circular(11),
              iconWidget: const PunkIcon(PunkGlyph.reset, size: 18),
              onTap: () => controller.update(
                layer.copyWith(
                  gain: 1,
                  muted: false,
                  duck: SoundSource.defaultDuck(layer.soundId!),
                  fadeIn: Duration.zero,
                  fadeOut: Duration.zero,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

enum _Handle { start, end, body }

/// Source trims stay anchored to the chosen insertion point on the video.
/// Dragging the waveform body changes only which part of the sound is heard.
class _SourceTrim extends StatefulWidget {
  const _SourceTrim({
    required this.layer,
    required this.controller,
    required this.peaks,
    required this.position,
    required this.positions,
    required this.onSeek,
  });

  final Caption layer;
  final CaptionController controller;
  final List<double>? peaks;
  final Duration position;
  final Stream<Duration>? positions;
  final ValueChanged<Duration> onSeek;

  @override
  State<_SourceTrim> createState() => _SourceTrimState();
}

class _SourceTrimState extends State<_SourceTrim> {
  ({_Handle handle, double x, Caption before})? _drag;

  ({Duration min, Duration max}) _bounds(Caption layer, _Handle handle) {
    final span = layer.end - layer.start;
    final minLength = span < const Duration(milliseconds: 1)
        ? span
        : const Duration(milliseconds: 1);
    final available = widget.controller.timelineDuration - layer.start;
    final from = layer.soundOffset;
    final to = from + span;
    final maxEnd = from + available;
    return switch (handle) {
      _Handle.start => (
        min: to > available ? to - available : Duration.zero,
        max: to - minLength,
      ),
      _Handle.end => (
        min: from + minLength,
        max: maxEnd < layer.soundDuration ? maxEnd : layer.soundDuration,
      ),
      _Handle.body => (min: Duration.zero, max: layer.soundDuration - span),
    };
  }

  void _edit(Caption layer, _Handle handle, Duration delta) {
    if (widget.controller.selected?.id != layer.id) return;
    final span = layer.end - layer.start;
    final from = layer.soundOffset;
    final to = from + span;
    final (:min, :max) = _bounds(layer, handle);
    final old = handle == _Handle.end ? to : from;
    final value = clampTimelinePosition(old + delta, min, max);
    final start = handle == _Handle.end ? from : value;
    final end = switch (handle) {
      _Handle.start => to,
      _Handle.end => value,
      _Handle.body => start + span,
    };
    final next = layer
        .trimTo(layer.start, layer.start + (end - start))
        .copyWith(
          soundOffset: start,
          outputTime:
              layer.outputTime || widget.controller.timeMap.plan != null,
        );
    widget.controller.update(next);
    if (_drag == null) widget.onSeek(next.start);
  }

  void _start(double x, Rect body) {
    final handle = body.contains(Offset(x, 0))
        ? _Handle.body
        : x < body.center.dx
        ? _Handle.start
        : _Handle.end;
    _drag = (handle: handle, x: x, before: widget.layer);
    widget.controller.beginGesture();
  }

  void _move(double x, double width) {
    final drag = _drag;
    if (drag == null || width <= 0 || !widget.controller.gestureActive) return;
    _edit(
      drag.before,
      drag.handle,
      drag.before.soundDuration * ((x - drag.x) / width),
    );
  }

  void _finish({bool cancel = false}) {
    final drag = _drag;
    if (drag == null) return;
    _drag = null;
    if (!widget.controller.gestureActive ||
        widget.controller.selected?.id != drag.before.id) {
      return;
    }
    if (cancel) {
      widget.controller.cancelGesture();
    } else {
      widget.controller.endGesture();
      widget.onSeek(drag.before.start);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final layer = widget.layer;
    final peaks = widget.peaks;
    final span = layer.end - layer.start;
    final duration =
        (layer.isCensor ? span : layer.soundDuration).inMicroseconds;
    final from = layer.isCensor ? Duration.zero : layer.soundOffset;
    final to = from + span;
    const inset = 6.0;
    final waveform = peaks == null
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: inset),
            child: RepaintBoundary(
              child: StreamBuilder<Duration>(
                stream: widget.positions,
                builder: (_, snapshot) {
                  final time = snapshot.data ?? widget.position;
                  final position = time - layer.start + from;
                  return Waveform(
                    peaks: peaks,
                    trim: !layer.isCensor,
                    start: from.inMicroseconds / duration,
                    end: to.inMicroseconds / duration,
                    muted: layer.muted,
                    position: layer.visibleAt(time)
                        ? position.inMicroseconds / duration
                        : null,
                  );
                },
              ),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (waveform != null)
          SizedBox(
            height: 52,
            child: PunkSurface(
              depth: PunkDepth.inset,
              child: LayoutBuilder(
                builder: (context, box) {
                  if (layer.isCensor) return waveform;
                  const grip = 12.0;
                  final width = box.maxWidth - 2 * inset;
                  // Use one hit region for pointer feedback and the gesture.
                  // A selection narrower than both grips only has trim handles.
                  final body = Rect.fromLTRB(
                    inset + width * from.inMicroseconds / duration + grip,
                    0,
                    inset + width * to.inMicroseconds / duration - grip,
                    box.maxHeight,
                  );
                  return MouseRegion(
                    cursor: SystemMouseCursors.resizeLeftRight,
                    child: GestureDetector(
                      dragStartBehavior: DragStartBehavior.down,
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragStart: (e) =>
                          _start(e.localPosition.dx, body),
                      onHorizontalDragUpdate: (e) =>
                          _move(e.localPosition.dx, width),
                      onHorizontalDragEnd: (_) => _finish(),
                      onHorizontalDragCancel: () => _finish(cancel: true),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          waveform,
                          if (!body.isEmpty)
                            Positioned.fromRect(
                              rect: body,
                              child: const MouseRegion(
                                cursor: SystemMouseCursors.move,
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        if (layer.isCensor)
          Text(
            l10n.censorTimingHint,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Theme.of(context).textColorSecondary),
          )
        else
          LayoutBuilder(
            builder: (context, box) {
              final half = (box.maxWidth - 8) / 2;
              final stack = half < MediaQuery.textScalerOf(context).scale(120);
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final start in [true, false])
                    SizedBox(
                      width: stack ? box.maxWidth : half,
                      child: TimecodeField(
                        label: start
                            ? l10n.soundSourceStart
                            : l10n.soundSourceEnd,
                        value: start ? from : to,
                        enabled: widget.controller.ready,
                        bounds: _bounds(
                          layer,
                          start ? _Handle.start : _Handle.end,
                        ),
                        onChanged: (time) => _edit(
                          layer,
                          start ? _Handle.start : _Handle.end,
                          time - (start ? from : to),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}
