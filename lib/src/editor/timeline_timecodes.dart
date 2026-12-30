import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import '../app/ui/units.dart';
import 'time/time_map.dart';
import 'timeline_position.dart';
import 'video_clock.dart';

const _timeFontSize = 13.0;

/// The playhead of [TimelineTimecodes]: what it shows, on which clock, and
/// where a typed time seeks.
typedef TimecodePlayhead = ({
  Duration position,
  VideoClock clock,
  ValueChanged<Duration> onSeek,
});

/// The layer editor shows [timeline], the playhead on the ruler of [map],
/// in video time and seeks the video. The simple trim view shows
/// [recording], the recording time of the frame on screen, and seeks the
/// recording itself, so a typed time stays exact. A trip through the video
/// clock could not keep it: a Reverse shows its first moment last, and a
/// Freeze & Skip never shows the footage it skips.
TimecodePlayhead timecodePlayhead({
  required bool layerEditor,
  required TimeMap map,
  required Duration timeline,
  required Duration recording,
  required ValueChanged<Duration> seekVideo,
  required ValueChanged<Duration> seekRecording,
}) => layerEditor
    ? (position: timeline, clock: VideoClock(map.start), onSeek: seekVideo)
    : (position: recording, clock: VideoClock.recording, onSeek: seekRecording);

/// Precise trim. Start and End name moments in the recording, so a typed
/// timestamp from OBS or ShadowPlay always cuts at that footage. The playhead
/// uses [clock], which is video time in the layer editor.
class TimelineTimecodes extends StatelessWidget {
  const TimelineTimecodes({
    super.key,
    required this.duration,
    this.outputDuration,
    required this.start,
    required this.end,
    required this.position,
    this.playheadDuration,
    this.clock = VideoClock.recording,
    this.layerEditor = false,
    required this.minimumRange,
    required this.enabled,
    required this.onStart,
    required this.onEnd,
    required this.onSeek,
  });

  /// The length of the recording. [start] and [end] are recording times.
  final Duration duration;

  /// The length of the edited video, shown when time edits change it.
  final Duration? outputDuration;
  final Duration start;
  final Duration end;

  /// The playhead as a timeline position, shown and typed on [clock].
  final Duration position;

  /// The end of the playhead's timeline. Defaults to [duration].
  final Duration? playheadDuration;
  final VideoClock clock;

  /// The layer editor reads the playhead in video time. The label names the
  /// clock, because Start and End always use recording time.
  final bool layerEditor;
  final Duration minimumRange;
  final bool enabled;
  final ValueChanged<Duration> onStart;
  final ValueChanged<Duration> onEnd;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(_timeFontSize);
    final timeline = playheadDuration ?? duration;
    final fieldWidth =
        24.0 +
        (timeline.inHours > 0 || duration.inHours > 0 ? 132.0 : 112.0) *
            math.max(1.0, scale / _timeFontSize);
    ({Duration min, Duration max}) bounds(TimelineTarget target) =>
        target == TimelineTarget.playhead
        ? (min: Duration.zero, max: timeline)
        : timelineBounds(
            target,
            duration: duration,
            start: start,
            end: end,
            minimumRange: minimumRange,
          );
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (target, label, value, onChanged) in [
              (
                TimelineTarget.start,
                l10n.timelineStartInRecording,
                start,
                onStart,
              ),
              (
                TimelineTarget.playhead,
                layerEditor
                    ? l10n.timelinePlayheadVideo
                    : l10n.timelinePlayheadRecording,
                position,
                onSeek,
              ),
              (TimelineTarget.end, l10n.timelineEndInRecording, end, onEnd),
            ])
              SizedBox(
                width: fieldWidth,
                child: TimecodeField(
                  label: label,
                  value: value,
                  bounds: bounds(target),
                  clock: target == TimelineTarget.playhead
                      ? clock
                      : VideoClock.recording,
                  enabled: enabled,
                  onChanged: onChanged,
                ),
              ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.segmentDuration(timecode(end - start)),
              style: TextStyle(
                color: outputDuration == null
                    ? theme.colorScheme.secondary
                    : theme.textColorSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (outputDuration case final result?)
              Text(
                '${l10n.timeVideo} ${timecode(result)}',
                style: TextStyle(
                  color: theme.colorScheme.secondary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class TimecodeField extends StatefulWidget {
  const TimecodeField({
    super.key,
    required this.label,
    required this.value,
    required this.bounds,
    required this.enabled,
    required this.onChanged,
    this.clock = VideoClock.recording,
    this.seconds = false,
  });

  final String label;
  final Duration value;
  final ({Duration min, Duration max}) bounds;
  final bool enabled;
  final ValueChanged<Duration> onChanged;

  /// Shows and reads times on this clock. [value], [bounds] and [onChanged]
  /// stay in timeline positions.
  final VideoClock clock;

  /// Shows a length in seconds, such as 1.5 s, instead of a position.
  final bool seconds;

  @override
  State<TimecodeField> createState() => _TimecodeFieldState();
}

class _TimecodeFieldState extends State<TimecodeField> {
  late final TextEditingController _controller;
  final _focus = FocusNode();
  String? _textAtFocus;
  String? _error;

  /// At rest the field shows milliseconds. Focus reveals the exact value.
  String _format(Duration value) => widget.seconds
      ? _secondsText(value, exact: false)
      : widget.clock.format(value);

  String _exact(Duration value) => widget.seconds
      ? _secondsText(value, exact: true)
      : widget.clock.formatExact(value);

  static String _secondsText(Duration value, {required bool exact}) {
    final microseconds = exact
        ? value.inMicroseconds
        : value.inMilliseconds * Duration.microsecondsPerMillisecond;
    final whole = microseconds ~/ Duration.microsecondsPerSecond;
    final fraction = (microseconds % Duration.microsecondsPerSecond)
        .toString()
        .padLeft(6, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return fraction.isEmpty ? '$whole' : '$whole.$fraction';
  }

  /// The typed time as shown, before [VideoClock.read].
  Duration? _parse(String text) {
    if (!widget.seconds) return parseSignedTimecode(text);
    var length = text.trim();
    if (length.endsWith('s')) {
      length = length.substring(0, length.length - 1).trimRight();
    }
    return parseTimecode(length.startsWith('.') ? '0$length' : length);
  }

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _format(widget.value));
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(covariant TimecodeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && oldWidget.enabled) {
      _textAtFocus = null;
      _error = null;
      _display(widget.value);
      _focus.unfocus();
    } else if (!_focus.hasFocus &&
        (oldWidget.value != widget.value ||
            oldWidget.clock != widget.clock ||
            oldWidget.seconds != widget.seconds)) {
      _display(widget.value);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (_focus.hasFocus) {
      // An unchanged field must never write a shortened idle label back.
      final exact = _exact(widget.value);
      _textAtFocus = exact;
      if (_controller.text != exact) {
        _controller.value = TextEditingValue(
          text: exact,
          selection: TextSelection(baseOffset: 0, extentOffset: exact.length),
        );
      }
    } else {
      _apply(showError: false);
    }
  }

  void _display(Duration value) {
    final text = _format(value);
    if (_controller.text == text) return;
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _setError(String? error) {
    if (_error != error) setState(() => _error = error);
  }

  void _restore() {
    _textAtFocus = null;
    _setError(null);
    _display(widget.value);
  }

  bool _apply({required bool showError}) {
    final original = _textAtFocus;
    if (original == null) return true;
    if (!widget.enabled || _controller.text == original) {
      _restore();
      return true;
    }

    final typed = _parse(_controller.text);
    var value = typed == null || widget.seconds
        ? typed
        : widget.clock.read(typed);
    final (:min, :max) = widget.bounds;
    // Idle fields show milliseconds. A time typed from one of them can miss
    // a boundary, such as the end of the previous edit, by less than one
    // millisecond. Snap it so the two line up exactly. A time typed with
    // more digits is taken as it is.
    if (value != null && typed!.inMicroseconds.remainder(1000) == 0) {
      const tolerance = Duration(milliseconds: 1);
      if ((value - min).abs() < tolerance) {
        value = min;
      } else if ((value - max).abs() < tolerance) {
        value = max;
      }
    }
    if (value == null || value < min || value > max) {
      if (!showError) {
        _restore();
        return true;
      }
      final l10n = context.l10n;
      _setError(
        widget.seconds
            ? value == null
                  ? l10n.timelineInvalidLength
                  : l10n.timelineLengthOutOfRange(
                      formatSeconds(l10n, min),
                      formatSeconds(l10n, max),
                    )
            : value == null
            ? l10n.timelineInvalidTime
            // Milliseconds are enough: a bound typed from this message is
            // within a millisecond of it, so it snaps to the exact bound.
            : l10n.timelineTimeOutOfRange(
                widget.clock.format(min),
                widget.clock.format(max),
              ),
      );
      return false;
    }

    _textAtFocus = null;
    _setError(null);
    _display(value);
    if (value != widget.value) widget.onChanged(value);
    return true;
  }

  void _submit() {
    if (_apply(showError: true)) _focus.unfocus();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final composing = _controller.value.composing;
      if (composing.isValid && !composing.isCollapsed) {
        return KeyEventResult.skipRemainingHandlers;
      }
      _submit();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _restore();
      _focus.unfocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _handleKey,
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        enabled: widget.enabled,
        selectAllOnFocus: true,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        onChanged: (_) => _setError(null),
        onEditingComplete: _submit,
        style: TextStyle(
          color: widget.enabled
              ? theme.textColorPrimary
              : theme.textColorDisabled,
          fontSize: _timeFontSize,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        decoration: InputDecoration(
          labelText: widget.label,
          labelStyle: TextStyle(
            color: theme.textColorSecondary,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          suffixText: widget.seconds
              ? context.l10n.durationSeconds('').trim()
              : null,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          errorText: _error,
          errorMaxLines: 8,
        ),
      ),
    );
  }
}
