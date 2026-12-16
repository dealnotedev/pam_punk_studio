import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/preview_seek_bar.dart';
import '../app/ui/preview_volume_control.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';

const _overlayInset = 12.0;
const _controlsPadding = 9.0;

/// Playback controls for a completed local export.
class ExportPreview extends StatelessWidget {
  const ExportPreview({
    super.key,
    required this.video,
    required this.aspectRatio,
    required this.playing,
    required this.position,
    required this.duration,
    required this.volume,
    required this.onTogglePlayback,
    required this.onSeek,
    required this.onVolumeChanged,
    required this.onToggleMute,
  });

  final Widget video;
  final double aspectRatio;
  final bool playing;
  final Duration position;
  final Duration duration;
  final double volume;
  final VoidCallback onTogglePlayback;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onToggleMute;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final frameRatio = math.max(1.0, aspectRatio);
        final width = math.min(
          box.maxWidth,
          MediaQuery.sizeOf(context).height * .55 * frameRatio,
        );
        final height = width / frameRatio;
        final frame = ClipPath(
          clipper: const ShapeBorderClipper(
            shape: BeveledRectangleBorder(
              borderRadius: BorderRadius.only(
                topRight: Radius.circular(9),
                bottomLeft: Radius.circular(12),
              ),
            ),
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onTogglePlayback,
            child: ColoredBox(
              color: Themes.dark.surfacePrimary,
              child: SizedBox(
                width: width,
                height: height,
                child: Center(
                  child: AspectRatio(aspectRatio: aspectRatio, child: video),
                ),
              ),
            ),
          ),
        );
        final overlay = width >= 416 && height >= 144;
        final barWidth = overlay ? width - 2 * _overlayInset : box.maxWidth;
        final available = barWidth - 2 * _controlsPadding;
        final compact =
            available < 420 || MediaQuery.textScalerOf(context).scale(12) > 16;
        return Center(
          heightFactor: 1,
          widthFactor: 1,
          child: _PreviewLayout(
            // Changing rows replaces the sliders and ends any active gesture.
            key: ValueKey((overlay, compact)),
            preview: this,
            frame: frame,
            overlay: overlay,
            compact: compact,
          ),
        );
      },
    );
  }
}

class _PreviewLayout extends StatefulWidget {
  const _PreviewLayout({
    super.key,
    required this.preview,
    required this.frame,
    required this.overlay,
    required this.compact,
  });
  final ExportPreview preview;
  final Widget frame;
  final bool overlay;
  final bool compact;

  @override
  State<_PreviewLayout> createState() => _PreviewLayoutState();
}

class _PreviewLayoutState extends State<_PreviewLayout> {
  bool _hovered = false;
  bool _focused = false;
  bool _adjustingVolume = false;
  Duration? _scrubPosition;

  @override
  Widget build(BuildContext context) {
    final bar = _controls(context);
    if (!widget.overlay) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [widget.frame, bar],
      );
    }
    final visible =
        !widget.preview.playing ||
        _hovered ||
        _focused ||
        _adjustingVolume ||
        _scrubPosition != null ||
        MediaQuery.accessibleNavigationOf(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Stack(
        children: [
          widget.frame,
          Positioned(
            left: _overlayInset,
            right: _overlayInset,
            bottom: _overlayInset,
            child: Focus(
              canRequestFocus: false,
              onFocusChange: (focused) => setState(() => _focused = focused),
              child: IgnorePointer(
                ignoring: !visible,
                child: AnimatedOpacity(
                  opacity: visible ? 1 : 0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 140),
                  child: bar,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _controls(BuildContext context) {
    final preview = widget.preview;
    final theme = Themes.dark;
    final l10n = context.l10n;
    final play = RippleIcon(
      size: 18,
      padding: 7,
      borderRadius: BorderRadius.circular(6),
      background: theme.buttonColorPrimary,
      hoverColor: theme.buttonTextColorPrimary.withValues(alpha: .15),
      onTap: preview.onTogglePlayback,
      iconWidget: PunkIcon(
        preview.playing ? PunkGlyph.pause : PunkGlyph.play,
        color: theme.buttonTextColorPrimary,
        size: 18,
        semanticLabel: preview.playing
            ? l10n.pauseExportedVideo
            : l10n.playExportedVideo,
      ),
    );
    final volume = PreviewVolumeControl(
      value: preview.volume.clamp(0.0, 100.0),
      onChanged: preview.onVolumeChanged,
      onToggleMute: preview.onToggleMute,
      onChangeStart: (_) => setState(() => _adjustingVolume = true),
      onChangeEnd: (_) => setState(() => _adjustingVolume = false),
      background: Colors.transparent,
      foreground: theme.textColorPrimary,
    );
    final seek = SizedBox(
      height: 30,
      child: PreviewSeekBar(
        overlay: true,
        position: preview.position,
        duration: preview.duration,
        label: l10n.highlightsPreviewPosition,
        onScrubPosition: (at) => setState(() => _scrubPosition = at),
        onSeek: preview.onSeek,
      ),
    );
    final scaler = MediaQuery.textScalerOf(context);
    final current = timecode(
      _scrubPosition ?? preview.position,
      showMilliseconds: false,
    );
    final total = timecode(preview.duration, showMilliseconds: false);
    final style = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: theme.textColorSecondary,
    );
    // Chakra Petch has proportional digits. Keep the rail still as the clock ticks.
    Widget stamp(String text, {bool active = false}) => SizedBox(
      width: scaler.scale(12) * total.length * .58,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          style: active ? style.copyWith(color: theme.textColorPrimary) : style,
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(_controlsPadding),
      decoration: ShapeDecoration(
        color: theme.surfacePrimary.withValues(alpha: .93),
        shape: const BeveledRectangleBorder(
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(10),
            bottomLeft: Radius.circular(10),
          ),
        ),
      ),
      child: widget.compact
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                seek,
                Row(
                  children: [
                    play,
                    const SizedBox(width: 8),
                    Expanded(
                      child: FittedBox(
                        alignment: AlignmentDirectional.centerStart,
                        fit: BoxFit.scaleDown,
                        child: Text(
                          l10n.playbackPosition(current, total),
                          style: style.copyWith(color: theme.textColorPrimary),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    volume,
                  ],
                ),
              ],
            )
          : Row(
              children: [
                play,
                const SizedBox(width: 12),
                stamp(current, active: true),
                const SizedBox(width: 2),
                Expanded(child: seek),
                const SizedBox(width: 2),
                stamp(total),
                const SizedBox(width: 14),
                SizedBox(
                  width: 1,
                  height: 18,
                  child: ColoredBox(color: theme.border),
                ),
                const SizedBox(width: 6),
                volume,
              ],
            ),
    );
  }
}
