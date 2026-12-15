import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import 'l10n/generated/updater_localizations.dart';
import 'update_view_model.dart';

class UpdaterHeader extends StatelessWidget {
  const UpdaterHeader({
    required this.phase,
    required this.cancelled,
    required this.title,
    required this.current,
    required this.latest,
    required this.packageSize,
    super.key,
  });

  final UpdatePhase phase;
  final bool cancelled;
  final String title;
  final String? current, latest, packageSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strings = UpdaterLocalizations.of(context);
    final status = switch (phase) {
      UpdatePhase.done ||
      UpdatePhase.current => (PunkGlyph.success, theme.positiveColor),
      UpdatePhase.error when cancelled => (PunkGlyph.info, theme.accentColor),
      UpdatePhase.error => (PunkGlyph.error, theme.colorScheme.error),
      _ => null,
    };
    final compact = MediaQuery.sizeOf(context).width < 500;
    final artWidth = compact ? 136.0 : 184.0;
    return Stack(
      alignment: Alignment.centerRight,
      children: [
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: artWidth,
          child: CustomPaint(
            painter: _SpeedLines(
              theme.accentColor,
              theme.colorScheme.secondary,
            ),
            child: Center(
              child: TitleBarHover(
                duration: const Duration(milliseconds: 280),
                builder: (blink) => RepaintBoundary(
                  child: PunkIcon(
                    PunkGlyph.pamUpdater,
                    size: compact ? 80 : 94,
                    blink: blink,
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(20, 20, artWidth, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: StudioWordmark(title: strings.appName),
                ),
              ),
              const SizedBox(height: 10),
              Semantics(
                header: true,
                liveRegion: true,
                child: Row(
                  children: [
                    if (status != null) ...[
                      PunkIcon(status.$1, size: 24, color: status.$2),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: compact ? 23 : 26,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          color: theme.textColorPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (current != null || latest != null) ...[
                const SizedBox(height: 10),
                _Versions(
                  current: current,
                  latest:
                      phase == UpdatePhase.done || phase == UpdatePhase.opening
                      ? null
                      : latest,
                  packageSize: packageSize,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Versions extends StatelessWidget {
  const _Versions({
    required this.current,
    required this.latest,
    required this.packageSize,
  });

  final String? current, latest, packageSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strings = UpdaterLocalizations.of(context);
    final cyan = theme.colorScheme.secondary;
    final style = TextStyle(
      color: theme.textColorSecondary,
      fontSize: 14,
      fontWeight: FontWeight.w600,
      height: 1.2,
    );
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (current case final installed?)
          Text(
            latest == null ? '${strings.installedLabel} $installed' : installed,
            semanticsLabel: '${strings.installedLabel} $installed',
            style: style,
          ),
        if (latest case final version?)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (current != null) ...[
                PunkIcon(
                  PunkGlyph.arrowForward,
                  size: 16,
                  color: theme.accentColor,
                ),
                const SizedBox(width: 10),
              ],
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: ShapeDecoration(
                    color: cyan.withValues(alpha: .10),
                    shape: BeveledRectangleBorder(
                      side: BorderSide(color: cyan.withValues(alpha: .44)),
                      borderRadius: const BorderRadius.only(
                        topRight: Radius.circular(6),
                        bottomLeft: Radius.circular(6),
                      ),
                    ),
                  ),
                  child: Text(
                    version,
                    semanticsLabel: '${strings.latestLabel} $version',
                    style: style.copyWith(
                      color: cyan,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        if (packageSize case final size?)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 4),
              PunkIcon(
                PunkGlyph.package,
                color: theme.textColorSecondary,
                size: 16,
              ),
              const SizedBox(width: 6),
              Text(size, style: style.copyWith(fontSize: 13)),
            ],
          ),
      ],
    );
  }
}

/// A small halftone print with diagonal streaks behind Pam.
class _SpeedLines extends CustomPainter {
  const _SpeedLines(this.violet, this.cyan);

  final Color violet, cyan;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(0, (size.height - size.width * 120 / 184) / 2);
    canvas.scale(size.width / 184);
    final ink = Paint();
    for (var x = 0; x < 21; x++) {
      for (var y = 0; y < 13; y++) {
        final offset = Offset(12 + x * 8, 12 + y * 8) - const Offset(96, 60);
        final strength = 1 - offset.distanceSquared / 7600;
        if (strength > 0) {
          ink.color = violet.withValues(alpha: strength * .65);
          canvas.drawCircle(offset + const Offset(96, 60), 1.5, ink);
        }
      }
    }

    void streak(double x, double y, double length, double height, Color color) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y)
          ..lineTo(x + length, y - length * .42)
          ..relativeLineTo(-height * .55, height)
          ..lineTo(x - height * .55, y + height)
          ..close(),
        ink..color = color,
      );
    }

    streak(32, 71, 130, 15, violet.withValues(alpha: .32));
    streak(22, 62, 76, 4, violet);
    streak(52, 93, 123, 6, violet.withValues(alpha: .65));
    streak(18, 93, 74, 3, cyan);
    streak(114, 34, 43, 3, cyan);
    streak(52, 107, 56, 3, violet);
  }

  @override
  bool shouldRepaint(_SpeedLines oldDelegate) =>
      oldDelegate.violet != violet || oldDelegate.cyan != cyan;
}
