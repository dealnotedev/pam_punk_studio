import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';

class PreviewPosition extends StatelessWidget {
  const PreviewPosition({
    super.key,
    required this.position,
    required this.duration,
    required this.edited,
    this.style,
  });

  final Duration position;
  final Duration duration;
  final bool edited;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = edited ? l10n.timeResult : l10n.timeSource;
    final value = l10n.playbackPosition(timecode(position), timecode(duration));
    return Text('$label · $value', style: style);
  }
}

class PreviewSourceButton extends StatelessWidget {
  const PreviewSourceButton({super.key, required this.onReturn});

  final VoidCallback? onReturn;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
    },
    child: CustomButton(
      theme: Themes.dark,
      style: CustomButtonStyle.secondary,
      text: context.l10n.timeMonitor,
      tooltip: context.l10n.timeBack,
      suffixIcon: PunkGlyph.close,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      onTap: onReturn,
    ),
  );
}

class PreviewCopyFrameButton extends StatelessWidget {
  const PreviewCopyFrameButton({
    super.key,
    required this.playing,
    required this.onCopyFrame,
    required this.background,
    required this.foreground,
  });

  final bool playing;
  final VoidCallback? onCopyFrame;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    if (playing) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 6),
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        child: RippleIcon(
          size: 16,
          padding: 6,
          borderRadius: BorderRadius.circular(6),
          background: background,
          hoverColor: foreground.withValues(alpha: 0.16),
          tooltip: context.l10n.previewCopyFrame,
          onTap: onCopyFrame,
          iconWidget: PunkIcon(PunkGlyph.copy, color: foreground, size: 16),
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
      borderRadius: BorderRadius.circular(12),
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
