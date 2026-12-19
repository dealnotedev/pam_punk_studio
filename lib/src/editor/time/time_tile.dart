import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/themes.dart';
import 'time_edit.dart';

String timeEditHint(BuildContext context, TimeKind kind) {
  final l10n = context.l10n;
  return switch (kind) {
    TimeKind.slowMotion => l10n.timeSlowHint,
    TimeKind.speedUp => l10n.timeFastHint,
    TimeKind.speedRamp => l10n.timeRampHint,
    TimeKind.freezeFrame => l10n.timeFreezeHint,
    TimeKind.pause => l10n.timePauseHint,
    TimeKind.reverse => l10n.timeReverseHint,
    TimeKind.replay => l10n.timeReplayHint,
    TimeKind.boomerang => l10n.timeBoomerangHint,
    TimeKind.stutter => l10n.timeStutterHint,
  };
}

class TimeTile extends StatefulWidget {
  const TimeTile({super.key, required this.kind, required this.onAdd});
  final TimeKind kind;
  final void Function(TimeKind, {required bool fromKeyboard}) onAdd;

  @override
  State<TimeTile> createState() => _TimeTileState();
}

class _TimeTileState extends State<TimeTile> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = widget.kind;
    final active = _hover || _focus;
    return Semantics(
      button: true,
      label: '${context.l10n.timeAdd} · ${kind.label}',
      hint: timeEditHint(context, kind),
      child: Material(
        clipBehavior: Clip.antiAlias,
        color: active ? theme.accentSubtle : theme.inputBackground,
        shape: BeveledRectangleBorder(
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(8),
            bottomLeft: Radius.circular(8),
          ),
          side: BorderSide(
            color: active ? theme.accentColor : theme.border,
            width: active ? 1.5 : .5,
          ),
        ),
        child: InkWell(
          onHover: (v) => setState(() => _hover = v),
          onFocusChange: (v) => setState(() => _focus = v),
          onTap: () => widget.onAdd(kind, fromKeyboard: _focus),
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 68,
                  child: TimeThumbnail(
                    kind: kind,
                    active: active && !MediaQuery.disableAnimationsOf(context),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Column(
                    spacing: 2,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        spacing: 4,
                        children: [
                          Expanded(
                            child: Text(
                              kind.label,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          PunkIcon(
                            PunkGlyph.add,
                            size: 15,
                            color: active
                                ? theme.accentColor
                                : theme.textColorSecondary,
                          ),
                        ],
                      ),
                      // The outcome is visible before a creator picks a tile.
                      Text(
                        timeEditHint(context, kind),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.textColorSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TimeThumbnail extends StatefulWidget {
  const TimeThumbnail({super.key, required this.kind, required this.active});
  final TimeKind kind;
  final bool active;
  @override
  State<TimeThumbnail> createState() => _TimeThumbnailState();
}

class _TimeThumbnailState extends State<TimeThumbnail>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this);
  late TimeEdit _edit;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(TimeThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.kind != oldWidget.kind || widget.active != oldWidget.active) {
      _sync();
    }
  }

  void _sync() {
    _edit = TimeEdit.defaults(widget.kind);
    if (!widget.active) {
      _clock.reset();
      return;
    }
    final base = switch (widget.kind) {
      TimeKind.stutter => const Duration(milliseconds: 320),
      TimeKind.pause => _edit.hold,
      TimeKind.boomerang ||
      TimeKind.replay => const Duration(milliseconds: 840),
      _ => const Duration(milliseconds: 1600),
    };
    _clock.repeat(period: _edit.outputDuration(base));
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _Flight(_clock, _edit, widget.active),
      child: widget.kind == TimeKind.pause
          ? const Align(
              alignment: Alignment(-.9, -.8),
              child: PunkIcon(PunkGlyph.pause, size: 16, color: _Flight._white),
            )
          : null,
    ),
  );
}

/// One original flight path illustrates each change to playback time.
class _Flight extends CustomPainter {
  _Flight(this.clock, this.edit, this.active) : super(repaint: clock);
  final Animation<double> clock;
  final TimeEdit edit;
  final bool active;
  static const _sky = Color(0xff13152f);
  static const _white = Color(0xfff5f6ff);
  static const _tints = [
    Color(0xff68e8ff),
    Color(0xffe4fd59),
    Color(0xffff79e7),
    Color(0xff70baff),
    Color(0xffff889b),
    Color(0xffff936f),
    Color(0xffa88cff),
    Color(0xff63ffb8),
    Color(0xffffcf57),
  ];

  double _source(double t) => switch (edit.kind) {
    TimeKind.reverse => 1 - t,
    TimeKind.replay || TimeKind.stutter => (t * edit.repeats) % 1,
    TimeKind.boomerang =>
      t < 1 / 3
          ? 3 * t
          : t < 2 / 3
          ? 2 - 3 * t
          : 3 * t - 2,
    TimeKind.freezeFrame => .52,
    // The flight and hold have equal lengths. Pause halfway across the tile.
    TimeKind.pause when t < .25 => 2 * t,
    TimeKind.pause when t > .75 => 2 * t - 1,
    TimeKind.pause => .5,
    // Integrate the linear rate curve and normalize by the mean speed.
    TimeKind.speedRamp =>
      t * (edit.speed + edit.speedAt(t)) / (edit.speed + edit.endSpeed),
    _ => t,
  };

  @override
  void paint(Canvas canvas, Size size) {
    final kind = edit.kind;
    final tint = _tints[kind.index];
    final tick = active
        ? clock.value
        : switch (kind) {
            TimeKind.replay => .35,
            TimeKind.stutter => .18,
            TimeKind.speedRamp => .73,
            TimeKind.speedUp => .68,
            TimeKind.reverse => .59,
            _ => .52,
          };
    final t = _source(tick);
    final backwards =
        kind == TimeKind.reverse ||
        kind == TimeKind.boomerang && tick > 1 / 3 && tick < 2 / 3;
    final paint = Paint();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / 156, size.height / 68);
    const sky = Rect.fromLTWH(0, 0, 156, 68);
    canvas.drawRect(
      sky,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_sky, Color.lerp(_sky, tint, .20)!],
        ).createShader(sky),
    );
    void block(double x, double y, double w, double h, Color color) =>
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), paint..color = color);
    void poly(List<Offset> points, Color color) =>
        canvas.drawPath(Path()..addPolygon(points, true), paint..color = color);
    for (int i = 0; i < 27; i++) {
      final x = (i * 43 - 24 * t) % 156;
      final y = (i * i * 5 + 3 * i + 4) % 49;
      final length = switch (kind) {
        TimeKind.speedUp => 11.0,
        TimeKind.speedRamp => 8 * t,
        _ => i % 4 == 0 ? 2.5 : 1.1,
      };
      block(
        x,
        y.toDouble(),
        length,
        1,
        tint.withValues(alpha: i % 3 == 0 ? .7 : .33),
      );
    }
    final moon = Offset(kind == TimeKind.reverse ? 32 : 123, 17);
    canvas.drawCircle(moon, 11, paint..color = tint.withValues(alpha: .36));
    canvas.drawCircle(
      moon + const Offset(-4, -2),
      9,
      paint..color = Color.lerp(_sky, tint, .07)!,
    );
    for (int i = 0; i < 14; i++) {
      final x = (i * 15 - t * 43) % 180 - 15;
      final high = 38.0 + (i * 7) % 18;
      poly([
        Offset(x - 9, 68),
        Offset(x + 9, high),
        Offset(x + 34, 68),
      ], Color.lerp(_sky, tint, .30)!);
      poly([
        Offset(x + 9, high),
        Offset(x + 18, 68),
        Offset(x + 34, 68),
      ], Color.lerp(_sky, tint, .13)!);
    }
    block(0, 60, 156, 8, _sky);
    for (int i = 0; i < 14; i++) {
      block((i * 12 - t * 96) % 168 - 6, 62, 6, 1, tint.withValues(alpha: .6));
    }

    final x = 17 + 122 * t;
    final y = 38 - 13 * math.sin(t * math.pi);
    if (kind == TimeKind.boomerang) {
      canvas.drawPath(
        Path()
          ..moveTo(22, 40)
          ..quadraticBezierTo(94, 57, 135, 41)
          ..cubicTo(152, 31, 148, 13, 126, 15)
          ..lineTo(84, 23),
        Paint()
          ..color = tint.withValues(alpha: .65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3,
      );
    }
    canvas.translate(x, y);
    canvas.scale(backwards ? -1 : 1, 1);
    canvas.rotate(-.28 * math.cos(math.pi * t) * (backwards ? -1 : 1));
    void ship(double dx, double alpha) {
      canvas.save();
      canvas.translate(dx, 0);
      final color = tint.withValues(alpha: alpha);
      poly(const [
        Offset(-12, -4),
        Offset(-5, -12),
        Offset(5, -4),
        Offset(5, 4),
        Offset(-8, 12),
        Offset(-12, 4),
      ], color);
      poly(const [
        Offset(-13, -4),
        Offset(9, -4),
        Offset(17, 0),
        Offset(9, 4),
        Offset(-13, 4),
      ], _white.withValues(alpha: alpha));
      block(-12, -2, 11, 4, color);
      block(4, -3, 5, 4, _sky.withValues(alpha: alpha));
      canvas.restore();
    }

    if (kind == TimeKind.stutter || kind == TimeKind.replay) {
      final gap = kind == TimeKind.replay ? 39.0 : 16.0;
      ship(-gap * 2, .2);
      ship(-gap, .5);
    }
    if (kind == TimeKind.freezeFrame || (kind == TimeKind.pause && t == .5)) {
      for (int i = 0; i < 3; i++) {
        final width = 43.0 + i * 7;
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset.zero,
            width: width,
            height: width * .72,
          ),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = tint.withValues(
              alpha: (.2 + .7 * ((tick * 3 + i) % 3) / 3),
            ),
        );
      }
    } else {
      final stretch = switch (kind) {
        TimeKind.slowMotion => .5,
        TimeKind.speedUp => 2.6,
        TimeKind.speedRamp => edit.speedAt(tick),
        _ => 1.0,
      };
      for (final i in [-1, 0, 1]) {
        final w = (i == 0 ? 22 : 12) * stretch;
        block(
          -w - 16,
          i * 4 - 1,
          w,
          2,
          tint.withValues(alpha: i == 0 ? .94 : .6),
        );
      }
    }
    ship(0, 1);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Flight old) => old.edit != edit || old.active != active;
}
