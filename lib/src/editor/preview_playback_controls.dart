import 'dart:async';

import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';

/// The time chip on the preview. [edited] positions are video time, where
/// 0:00 is the first frame of the exported clip. Otherwise the chip shows
/// recording time.
class PreviewPosition extends StatelessWidget {
  const PreviewPosition({
    super.key,
    required this.position,
    required this.duration,
    required this.edited,
    this.compact = false,
    this.style,
  });

  final Duration position;
  final Duration duration;
  final bool edited;

  /// Only the recording clock has an implicit label in the compact transport.
  final bool compact;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = edited ? l10n.timeVideo : l10n.timeRecording;
    final current = timecode(position);
    final total = timecode(duration);
    final value = l10n.playbackPosition(current, total);
    final description = '$label · $value';
    if (!compact) return Text(description, style: style);
    return LayoutBuilder(
      builder: (context, box) {
        // Stack the two times before a narrow slot makes them illegible.
        // Keep the full clock name available to screen readers in both layouts.
        final stacked = box.maxWidth < (duration.inHours > 0 ? 180 : 138);
        final display = stacked ? '$current\n$total' : value;
        return FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            edited ? '$label · $display' : display,
            textAlign: TextAlign.end,
            semanticsLabel: description,
            style: style,
          ),
        );
      },
    );
  }
}

class PreviewCopyFrameButton extends StatelessWidget {
  const PreviewCopyFrameButton({
    super.key,
    required this.playing,
    required this.onCopyFrame,
    required this.background,
    required this.foreground,
    this.inline = false,
  });

  final bool playing;
  final VoidCallback? onCopyFrame;
  final Color background;
  final Color foreground;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    if (playing) return const SizedBox.shrink();
    final size = inline ? 18.0 : 16.0;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: inline ? 8 : 6),
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        child: RippleIcon(
          size: size,
          padding: inline ? 8 : 6,
          borderRadius: BorderRadius.circular(inline ? 17 : 10),
          background: background,
          hoverColor: foreground.withValues(alpha: 0.16),
          tooltip: context.l10n.previewCopyFrame,
          onTap: onCopyFrame,
          iconWidget: PunkIcon(PunkGlyph.copy, color: foreground, size: size),
        ),
      ),
    );
  }
}

/// A single row of controls for the clip view. The clock, volume and speed
/// subscribe independently so clock ticks do not rebuild the buttons.
class PreviewTransport extends StatelessWidget {
  const PreviewTransport({
    super.key,
    required this.volume,
    required this.speed,
    required this.clock,
    required this.playing,
    required this.onTogglePlayback,
    required this.onPreviousFrame,
    required this.onNextFrame,
    required this.onCopyFrame,
    this.tools,
    this.onExpand,
    this.expanded = false,
  });

  final Widget volume;
  final Widget speed;
  final Widget clock;
  final bool playing;
  final VoidCallback? onTogglePlayback;
  final VoidCallback? onPreviousFrame;
  final VoidCallback? onNextFrame;
  final VoidCallback? onCopyFrame;

  /// When [fitsTools] allows, the caller can place trim tools beside playback.
  final Widget? tools;
  final VoidCallback? onExpand;
  final bool expanded;

  static bool fitsTools(
    double width,
    TextScaler scaler, {
    required double toolsWidth,
  }) {
    // The clock and speed labels grow on the left. Reserve the same extra
    // width on the right so the playback keys always stay centered.
    final extra = scaler.scale(14) - 14;
    // The middle keys and their outer gaps take 168 px. Allow another
    // 50 px after the tools for the expand action and its gap.
    final minimum = 168 + 2 * (toolsWidth + 50);
    return width >= minimum + (extra > 0 ? extra * 24 : 0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final inlineTools = tools;
    // Keep the clock stationary when the copy action hides during playback.
    final copy = SizedBox(
      width: 42,
      child: PreviewCopyFrameButton(
        inline: true,
        playing: playing,
        onCopyFrame: onCopyFrame,
        background: theme.surfacePrimary,
        foreground: theme.textColorPrimary,
      ),
    );
    final sideGap = inlineTools == null ? 8.0 : 14.0;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
            ActivateIntent(),
      },
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    volume,
                    const Gap(12),
                    speed,
                    if (inlineTools != null) ...[const Gap(22), clock, copy],
                  ],
                ),
              ),
            ),
            Gap(sideGap),
            _TransportKey(
              label: l10n.previewPreviousFrame,
              glyph: PunkGlyph.skipBack,
              onTap: onPreviousFrame,
            ),
            const Gap(14),
            _TransportKey(
              label: playing
                  ? l10n.pausePlaybackShortcut
                  : l10n.playSegmentShortcut,
              glyph: playing ? PunkGlyph.pause : PunkGlyph.play,
              onTap: onTogglePlayback,
              primary: true,
              selected: playing,
            ),
            const Gap(14),
            _TransportKey(
              label: l10n.previewNextFrame,
              glyph: PunkGlyph.skipForward,
              onTap: onNextFrame,
            ),
            Gap(sideGap),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (inlineTools != null)
                    Expanded(child: inlineTools)
                  else ...[
                    Flexible(child: clock),
                    copy,
                  ],
                  if (onExpand != null) ...[
                    Gap(inlineTools == null ? 10 : 16),
                    _TransportKey(
                      label: expanded
                          ? l10n.previewRestore
                          : l10n.previewExpand,
                      glyph: expanded
                          ? PunkGlyph.exitFullscreen
                          : PunkGlyph.maximize,
                      onTap: onExpand,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TransportKey extends StatelessWidget {
  const _TransportKey({
    required this.label,
    required this.glyph,
    required this.onTap,
    this.primary = false,
    this.selected = false,
  });

  final String label;
  final PunkGlyph glyph;
  final VoidCallback? onTap;
  final bool primary;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final diameter = primary ? 44.0 : 34.0;
    return Semantics(
      label: label,
      enabled: onTap != null,
      button: true,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: PunkAction(
          onTap: onTap,
          selected: selected,
          radius: diameter / 2,
          child: SizedBox.square(
            dimension: diameter,
            child: Center(
              child: AnimatedSwitcher(
                duration: PunkMotion.duration(context),
                child: PunkIcon(
                  glyph,
                  key: ValueKey(glyph),
                  size: primary ? 21 : 18,
                  color: onTap == null
                      ? theme.textColorDisabled
                      : primary
                      ? theme.accentColor
                      : theme.textColorPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PreviewPlaybackControls extends StatefulWidget {
  const PreviewPlaybackControls({
    super.key,
    required this.playing,
    required this.layerEditor,
    required this.hasLayers,
    required this.onTogglePlayback,
    required this.iconSize,
    required this.padding,
    required this.background,
    required this.foreground,
    required this.child,
  });

  final bool playing;
  final bool layerEditor;
  final bool hasLayers;
  final VoidCallback? onTogglePlayback;
  final double iconSize;
  final double padding;
  final Color background;
  final Color foreground;
  final Widget child;

  @override
  State<PreviewPlaybackControls> createState() =>
      _PreviewPlaybackControlsState();
}

class _PreviewPlaybackControlsState extends State<PreviewPlaybackControls> {
  static const _hideDelay = Duration(seconds: 2);
  static const _fadeDuration = Duration(milliseconds: 150);

  Timer? _hideTimer;
  bool _mouseOverPreview = false;
  bool _buttonTimedOut = false;
  bool _focused = false;
  // Keep the current icon while it fades out.
  bool _buttonShowsPause = false;

  @override
  void initState() {
    super.initState();
    _restartHideTimer();
  }

  @override
  void didUpdateWidget(covariant PreviewPlaybackControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing == widget.playing &&
        oldWidget.layerEditor == widget.layerEditor) {
      return;
    }
    if (oldWidget.layerEditor != widget.layerEditor) _focused = false;
    _buttonShowsPause = widget.playing && (_mouseOverPreview || _focused);
    _buttonTimedOut = false;
    _restartHideTimer();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    if (widget.playing && !_mouseOverPreview) return;
    if (!widget.playing && widget.layerEditor) return;
    _hideTimer = Timer(
      _hideDelay,
      () => setState(() => _buttonTimedOut = true),
    );
  }

  void _showButtonTemporarily() {
    if (_buttonTimedOut) setState(() => _buttonTimedOut = false);
    _restartHideTimer();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final showButton =
        _focused || !_buttonTimedOut && (!widget.playing || _mouseOverPreview);
    final playbackButton = RippleIcon(
      size: widget.iconSize,
      padding: widget.padding,
      borderRadius: BorderRadius.circular(widget.iconSize / 2 + widget.padding),
      background: widget.background,
      hoverColor: widget.foreground.withValues(alpha: 0.16),
      onTap: widget.onTogglePlayback,
      iconWidget: PunkIcon(
        _buttonShowsPause ? PunkGlyph.pause : PunkGlyph.play,
        color: widget.foreground,
        size: widget.iconSize,
        semanticLabel: widget.playing
            ? l10n.pausePlaybackShortcut
            : l10n.playSegmentShortcut,
      ),
    );
    final button = IgnorePointer(
      ignoring: !showButton,
      child: AnimatedOpacity(
        opacity: showButton ? 1 : 0,
        alwaysIncludeSemantics: true,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : _fadeDuration,
        curve: Curves.easeInOut,
        child: playbackButton,
      ),
    );
    return MouseRegion(
      onEnter: (_) {
        setState(() {
          _mouseOverPreview = true;
          _buttonShowsPause = widget.playing;
        });
        _showButtonTemporarily();
      },
      onExit: (_) {
        setState(() => _mouseOverPreview = false);
        if (widget.playing) _hideTimer?.cancel();
      },
      onHover: (_) => _showButtonTemporarily(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (!widget.layerEditor || !widget.hasLayers)
            Center(
              child: widget.layerEditor
                  ? ExcludeFocus(
                      excluding: !showButton,
                      child: ExcludeSemantics(
                        excluding: !showButton,
                        child: button,
                      ),
                    )
                  : Focus(
                      canRequestFocus: false,
                      onFocusChange: (focused) => setState(() {
                        _focused = focused;
                        if (focused) _buttonShowsPause = widget.playing;
                      }),
                      // The small editor has no other playback button.
                      // IgnorePointer drops the tap action while faded.
                      child: Semantics(
                        onTap: showButton ? null : widget.onTogglePlayback,
                        child: button,
                      ),
                    ),
            ),
        ],
      ),
    );
  }
}
