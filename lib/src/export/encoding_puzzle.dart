import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/widgets.dart' hide Image;

/// Progress releases whole pieces. Once released, each piece lands on its own
/// clock even when the encoder stops sending progress reports.
class EncodingPuzzle extends StatefulWidget {
  const EncodingPuzzle({
    super.key,
    required this.frame,
    required this.seed,
    required this.progress,
    required this.motion,
  });

  final Image frame;
  final int seed;
  final double progress;
  final bool motion;

  @override
  State<EncodingPuzzle> createState() => _EncodingPuzzleState();
}

class _EncodingPuzzleState extends State<EncodingPuzzle>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController.unbounded(vsync: this);
  late final _board = _PuzzlePainter(widget.frame, widget.seed, _clock);

  @override
  void initState() {
    super.initState();
    _board.reveal(
      widget.progress,
      motion: widget.motion && widget.progress < 1,
    );
  }

  @override
  void didUpdateWidget(EncodingPuzzle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.progress != oldWidget.progress ||
        widget.motion != oldWidget.motion) {
      _board.reveal(widget.progress, motion: widget.motion);
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ClipRect(child: CustomPaint(painter: _board));
}

/// All geometry is measured in puzzle cells, so resizing keeps the same cut.
final class _PuzzlePainter extends CustomPainter {
  _PuzzlePainter(this.frame, int seed, this._clock) : super(repaint: _clock) {
    final aspectRatio = frame.width / frame.height;
    final random = math.Random(seed);
    final columns = math.sqrt(32 * aspectRatio).round().clamp(2, 16);
    final rows = math.sqrt(32 / aspectRatio).round().clamp(2, 16);
    _board = Rect.fromLTWH(0, 0, columns.toDouble(), rows.toDouble());

    // Adjacent pieces trace the same tab in opposite directions.
    double tab() => random.nextBool() ? .19 : -.19;
    final above = List.filled(columns, 0.0);
    for (var row = 0; row < rows; row++) {
      var left = 0.0;
      for (var column = 0; column < columns; column++) {
        final x = column.toDouble();
        final y = row.toDouble();
        final right = column == columns - 1 ? 0.0 : tab();
        final bottom = row == rows - 1 ? 0.0 : tab();
        final path = Path()..moveTo(x, y);
        _edge(path, x, y, 1, 0, above[column]);
        _edge(path, x + 1, y, 0, 1, right);
        _edge(path, x + 1, y + 1, -1, 0, bottom);
        _edge(path, x, y + 1, 0, -1, left);
        path.close();
        above[column] = bottom;
        left = right;

        final center = Offset(x + .5, y + .5);
        _pieces.add(
          _Piece(
            path: path,
            center: center,
            order: random.nextDouble() + .36 * (center.dx / columns - .5).abs(),
            angle: (random.nextDouble() - .5) * .5,
            shift: Offset(random.nextDouble() - .5, random.nextDouble() - .5),
          ),
        );
      }
    }
    _pieces.sort((a, b) => a.order.compareTo(b.order));
  }

  late final Rect _board;
  final Image frame;
  final AnimationController _clock;
  static const _flightMs = 320.0;
  final _starts = <double>[];
  final _pieces = <_Piece>[];
  final _filled = Path();
  int _placed = 0;

  final _photo = Paint()..filterQuality = FilterQuality.low;
  final _background = Paint()..color = const Color(0xFF141331);
  final _line = Paint()..style = PaintingStyle.stroke;
  final _shadow = Paint()
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, .08);

  static void _edge(
    Path path,
    double x,
    double y,
    double dx,
    double dy,
    double tab,
  ) {
    if (tab != 0) {
      final tx = dx == 0 ? x + tab : x;
      final ty = dy == 0 ? y + tab : y;
      path
        ..lineTo(x + .35 * dx, y + .35 * dy)
        ..cubicTo(
          x + .49 * dx,
          y + .49 * dy,
          tx + .33 * dx,
          ty + .33 * dy,
          tx + .5 * dx,
          ty + .5 * dy,
        )
        ..cubicTo(
          tx + .67 * dx,
          ty + .67 * dy,
          x + .51 * dx,
          y + .51 * dy,
          x + .65 * dx,
          y + .65 * dy,
        );
    }
    path.lineTo(x + dx, y + dy);
  }

  void reveal(double progress, {required bool motion}) {
    final target = (progress.clamp(0.0, 1.0) * _pieces.length).floor();
    if (!motion || target < _starts.length) {
      _starts
        ..clear()
        ..addAll(List.filled(target, 0.0));
      _clock.value = _flightMs;
      return;
    }
    final added = target - _starts.length;
    if (added == 0) return;

    // Keep flights already in progress untouched. Stagger only new pieces,
    // bounding the delay even if one report unlocks most of the board.
    final now = _clock.value;
    final first = _starts.isEmpty ? now : math.max(now, _starts.last);
    final gap = math.min(55.0, (now + 180 - first) / math.max(1, added - 1));
    for (var i = 0; i < added; i++) {
      _starts.add(first + i * gap);
    }
    final end = _starts.last + _flightMs;
    _clock.animateTo(
      end,
      duration: Duration(milliseconds: (end - now).round()),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final source = Rect.fromLTWH(
      0,
      0,
      frame.width.toDouble(),
      frame.height.toDouble(),
    );
    _photo.color = const Color(0xFFFFFFFF);
    final now = _clock.value;
    final placed = _starts
        .takeWhile((start) => start + _flightMs <= now)
        .length;
    if (placed == _pieces.length) {
      canvas.drawImageRect(frame, source, Offset.zero & size, _photo);
      return;
    }

    // Only landed pieces contribute to the image clip and its outline.
    if (placed < _placed) {
      _filled.reset();
      _placed = 0;
    }
    while (_placed < placed) {
      _filled.addPath(_pieces[_placed].path, Offset.zero);
      _placed++;
    }

    final width = size.width / _board.width;
    final height = size.height / _board.height;
    final stroke = math.max(.012, .65 / math.min(width, height));
    final fade = _starts.length == _pieces.length
        ? _ease(1 - (now - _starts.last) / _flightMs)
        : 1.0;
    canvas.save();
    canvas.scale(width, height);
    canvas.drawRect(_board, _background);
    if (placed > 0) {
      canvas.save();
      canvas.clipPath(_filled);
      canvas.drawImageRect(frame, source, _board, _photo);
      canvas.restore();
      canvas.drawPath(
        _filled,
        _line
          ..strokeWidth = stroke
          ..color = const Color(0xFF0B082A).withValues(alpha: .59 * fade),
      );
    }

    for (var i = placed; i < _starts.length && _starts[i] < now; i++) {
      final piece = _pieces[i];
      final t = (now - _starts[i]) / _flightMs;
      final alpha = _ease(2 * t);
      final lift = (1 - t) * (1 - t);
      final center = piece.center + piece.shift * lift;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(piece.angle * lift);
      canvas.scale(1 + .23 * lift);
      canvas.translate(-piece.center.dx, -piece.center.dy);
      canvas.save();
      canvas.translate(0, .07);
      canvas.drawPath(
        piece.path,
        _shadow
          ..color = const Color(0xFF0A081D)
              .withValues(alpha: .84 * alpha * (1 - t)),
      );
      canvas.restore();
      canvas.save();
      canvas.clipPath(piece.path);
      _photo.color = const Color(0xFFFFFFFF).withValues(alpha: alpha);
      canvas.drawImageRect(frame, source, _board, _photo);
      canvas.restore();
      canvas.drawPath(
        piece.path,
        _line
          ..strokeWidth = stroke * 1.75
          ..color = const Color(0xFF8AF8FF)
              .withValues(alpha: alpha * _ease((1 - t) * 4)),
      );
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PuzzlePainter oldDelegate) => oldDelegate != this;

  static double _ease(double value) {
    final t = value.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }
}

final class _Piece {
  const _Piece({
    required this.path,
    required this.center,
    required this.order,
    required this.angle,
    required this.shift,
  });

  final Path path;
  final Offset center;
  final double order;
  final double angle;
  final Offset shift;
}
