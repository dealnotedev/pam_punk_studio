import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import 'timeline_position.dart';

const _timeFontSize = 13.0;

class TimelineTimecodes extends StatelessWidget {
  const TimelineTimecodes({
    super.key,
    required this.duration,
    this.outputDuration,
    this.sourceDuration,
    required this.start,
    required this.end,
    required this.position,
    required this.minimumRange,
    required this.enabled,
    required this.onStart,
    required this.onEnd,
    required this.onSeek,
  });

  final Duration duration;
  final Duration? outputDuration;
  final Duration? sourceDuration;
  final Duration start;
  final Duration end;
  final Duration position;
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
    final fieldWidth =
        18.0 +
        (duration.inHours > 0 ? 110.0 : 91.0) *
            math.max(1.0, scale / _timeFontSize);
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
              (TimelineTarget.start, l10n.timelineStartTime, start, onStart),
              (
                TimelineTarget.playhead,
                l10n.timelinePlayheadTime,
                position,
                onSeek,
              ),
              (TimelineTarget.end, l10n.timelineEndTime, end, onEnd),
            ])
              SizedBox(
                width: fieldWidth,
                child: TimecodeField(
                  label: label,
                  value: value,
                  bounds: timelineBounds(
                    target,
                    duration: duration,
                    start: start,
                    end: end,
                    minimumRange: minimumRange,
                  ),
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
              l10n.segmentDuration(timecode(sourceDuration ?? end - start)),
              style: TextStyle(
                color: theme.textColorSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (outputDuration case final result?)
              Text(
                '${l10n.timeResult} ${timecode(result)}',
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
    this.showFullPrecision = false,
  });

  final String label;
  final Duration value;
  final ({Duration min, Duration max}) bounds;
  final bool enabled;
  final ValueChanged<Duration> onChanged;
  final bool showFullPrecision;

  @override
  State<TimecodeField> createState() => _TimecodeFieldState();
}

class _TimecodeFieldState extends State<TimecodeField> {
  late final TextEditingController _controller;
  final _focus = FocusNode();
  String? _textAtFocus;
  String? _error;

  String _format(Duration value) =>
      widget.showFullPrecision ? editableTimecode(value) : timecode(value);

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
            oldWidget.showFullPrecision != widget.showFullPrecision)) {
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
      final exact = editableTimecode(widget.value);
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

    final value = parseTimecode(_controller.text);
    final (:min, :max) = widget.bounds;
    if (value == null || value < min || value > max) {
      if (!showError) {
        _restore();
        return true;
      }
      final l10n = context.l10n;
      _setError(
        value == null
            ? l10n.timelineInvalidTime
            : l10n.timelineTimeOutOfRange(
                editableTimecode(min),
                editableTimecode(max),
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
          labelStyle: TextStyle(color: theme.textColorSecondary, fontSize: 13),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 9,
            vertical: 8,
          ),
          errorText: _error,
          errorMaxLines: 8,
        ),
      ),
    );
  }
}
