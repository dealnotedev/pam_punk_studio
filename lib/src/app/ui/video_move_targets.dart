part of 'video_recycle_drag.dart';

/// The recognizer owns the pointer until release. It needs the same row and
/// paging bounds as the overlay, including between two rendered frames.
class _MoveListLayout {
  const _MoveListLayout({
    required this.rect,
    required this.bin,
    required this.rows,
    required this.canScroll,
    required this.rowHeight,
    required this.header,
    required this.corner,
    required this.pickup,
  });

  final Rect rect;
  final Rect bin;
  final int rows;
  final bool canScroll;
  final double rowHeight;
  final double header;
  final Alignment corner;
  final Rect pickup;

  // Compare the edges of the actual rectangles, including wide thumbnails
  // and pickups near the edge of a card. Centers alone can hide an overlap.
  static Offset _gap(Rect a, Rect b) => Offset(
    math.max(0.0, math.max(a.left - b.right, b.left - a.right)),
    math.max(0.0, math.max(a.top - b.bottom, b.top - a.bottom)),
  );

  static _MoveListLayout? fit(
    Size window,
    Rect thumbnail,
    Rect pickup,
    int folderCount,
    TextScaler textScaler,
  ) {
    final area = (Offset.zero & window).deflate(_RecycleCorner._inset);
    final rowHeight = math.max(30.0, textScaler.scale(13) * 1.4 + 8);
    final header = math.max(42.0, textScaler.scale(16) * 1.4 + 8);
    final pathSpace = _MovePath.gap + _MovePath.maxHeight(textScaler);
    final width = math.min(
      area.width,
      math.max(window.width <= 600 ? 214.0 : 230.0, textScaler.scale(14) * 14),
    );
    final fixedHeight = header + 12;
    if (width < 150) return null;

    // The usual triangle has the list diagonally across from the pickup
    // and the bin at the other end of that edge. Try all corner pairs once
    // so a tall list or a narrow window can use the other axis instead.
    final preferRight = pickup.center.dx < area.center.dx;
    final preferBottom = pickup.center.dy < area.center.dy;
    final maxRows = math.min(9, folderCount);
    _MoveListLayout? best;
    var bestClearance = -1.0;
    var bestScore = double.negativeInfinity;
    for (var rows = maxRows; rows > 0; rows--) {
      final height = fixedHeight + rows * rowHeight;
      if (height + pathSpace > area.height) continue;
      for (final corner in _RecycleCorner.values) {
        final align = corner.alignment;
        final list = align.inscribe(Size(width, height), area);
        final listGap = _gap(list, pickup).distance;
        final thumbnailGap = _gap(list, thumbnail).distance;
        for (final other in _RecycleCorner.values) {
          if (other == corner) continue;
          final bin = other.targetIn(window, compact: true);
          final separation = _gap(list, bin);
          // The path can span the window. Keep its strip clear of the bin.
          if (other.alignment.y != align.y && separation.dy < pathSpace + 6) {
            continue;
          }
          // A lifted card must never touch both a row and the bin.
          final inset = align.y < 0 ? 6.0 : header + 6;
          if (separation.dx < pickup.width &&
              separation.dy + inset < pickup.height) {
            continue;
          }
          final binGap = _gap(bin, pickup).distance;
          if (binGap <= _RecyclePanRecognizer._pickupDistance) continue;

          // Leave room to start the gesture. Give the destructive target
          // twice the clearance so a small initial motion stays safe.
          final clearance = math.min(
            2 * _RecyclePanRecognizer._pickupDistance,
            math.min(listGap, binGap / 2),
          );
          if (clearance < bestClearance) continue;

          // Reward distance up to a comfortable reach. Past that point,
          // showing more folders is more useful than adding empty space.
          final listSpace = math.min(listGap, thumbnailGap + header);
          final binSpace = math.min(
            binGap,
            _gap(bin, thumbnail).distance + header,
          );
          final spread =
              2 * math.min(listSpace, pickup.height) +
              math.min(binSpace, pickup.height) +
              math.min(separation.distance / 2, pickup.width);
          // Prefer four useful rows before trading extra distance for
          // capacity. Break close decisions in favor of the usual triangle.
          final capacity = 2 * math.min(rows, 4) + rows / 2;
          var score = spread + rowHeight * capacity;
          if ((align.x > 0) == preferRight) score += rowHeight;
          if ((align.y > 0) == preferBottom) score += rowHeight;
          if (other.alignment.x != align.x) score += rowHeight;
          if ((other.alignment.y > 0) == preferBottom) score += rowHeight / 2;
          if (clearance == bestClearance && score <= bestScore) continue;
          bestScore = score;
          bestClearance = clearance;
          best = _MoveListLayout(
            rect: list,
            bin: bin,
            rows: rows,
            canScroll: folderCount > rows,
            rowHeight: rowHeight,
            header: header,
            corner: align,
            pickup: pickup,
          );
        }
      }
    }
    return best;
  }

  Rect get down => Rect.fromCenter(
    center: Offset(rect.right - 61, rect.top + header / 2),
    width: 26,
    height: 26,
  );
  Rect get up => down.shift(const Offset(-30, 0));
  Rect get cancel => Rect.fromCenter(
    center: Offset(rect.right - 26, rect.top + header / 2),
    width: 32,
    height: 24,
  );

  VideoMoveDestination? overlappingFolder(
    Rect card,
    List<VideoMoveDestination> folders,
    int first,
    VideoMoveDestination? previous,
  ) {
    if (!rect.overlaps(card)) return null;
    // At large text sizes the whole list might not fit clear of the pickup.
    // Avoid a drop on a row that appeared beneath a barely moved clip.
    if (rect.overlaps(pickup) &&
        (card.center - pickup.center).distance < rowHeight) {
      return null;
    }
    final width = rect.width - 16 - (canScroll ? 11 : 0);
    final firstRow = Rect.fromLTWH(
      rect.left + 8,
      rect.top + header + 6,
      width,
      rowHeight,
    );
    VideoMoveDestination? best;
    var bestArea = 0.0;
    var bestDistance = double.infinity;
    for (var i = 0; i < rows; i++) {
      final row = firstRow.shift(Offset(0, i * rowHeight));
      final overlap = card.intersect(row);
      if (overlap.isEmpty) continue;
      final area = overlap.width * overlap.height;
      final distance = (row.center.dy - card.center.dy).abs();
      final folder = folders[first + i];
      // Several rows can fit beneath the lifted thumbnail. A full row wins
      // over a grazing edge, then the nearest row wins. Keep exact ties stable.
      if (area > bestArea ||
          (area == bestArea &&
              (distance < bestDistance ||
                  distance == bestDistance && folder == previous))) {
        best = folder;
        bestArea = area;
        bestDistance = distance;
      }
    }
    return best;
  }
}

class _MovePath extends StatelessWidget {
  const _MovePath({
    required this.layout,
    required this.window,
    required this.path,
  });

  final _MoveListLayout layout;
  final Size window;
  final String path;

  static const gap = 10.0;
  static const _fontSize = 13.0;
  static const _lineHeight = 1.3;
  static final _separator = RegExp(r'[/\\]');

  static double maxHeight(TextScaler scaler) =>
      (scaler.scale(_fontSize) * _lineHeight * 2).ceilToDouble() + 20;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final above = layout.corner.y > 0;
    final left = layout.corner.x < 0;
    return Positioned(
      left: left ? layout.rect.left : null,
      right: left ? null : window.width - layout.rect.right,
      top: above ? null : layout.rect.bottom + gap,
      bottom: above ? window.height - layout.rect.top + gap : null,
      child: IgnorePointer(
        child: Container(
          constraints: BoxConstraints(
            maxWidth: window.width - 2 * _RecycleCorner._inset,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: theme.surfaceSecondary,
            border: Border.all(color: theme.border),
            borderRadius: BorderRadius.circular(7),
            boxShadow: theme.cardShadow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PunkIcon(
                PunkGlyph.folderOpen,
                size: 18,
                color: theme.colorScheme.secondary,
              ),
              const Gap(9),
              Flexible(child: LayoutBuilder(builder: _pathText)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pathText(BuildContext context, BoxConstraints constraints) {
    final theme = Theme.of(context);
    final style = DefaultTextStyle.of(context).style.copyWith(
      fontSize: _fontSize,
      height: _lineHeight,
      fontWeight: FontWeight.w600,
      color: theme.textColorSecondary,
    );
    // Keep a trailing slash with the folder name, including for drive roots.
    final leaf = path.lastIndexOf(_separator, math.max(0, path.length - 2)) + 1;
    final name = TextSpan(
      text: path.substring(leaf),
      style: TextStyle(
        fontWeight: FontWeight.w700,
        color: theme.colorScheme.secondary,
      ),
    );
    TextSpan label(String parent) =>
        TextSpan(style: style, text: parent, children: [name]);

    final parent = path.substring(0, leaf);
    final painter = TextPainter(
      text: label(parent),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    try {
      return Text.rich(
        label(_wrap(parent, painter, constraints.maxWidth)),
        textDirection: TextDirection.ltr,
        softWrap: false,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        semanticsLabel: path,
      );
    } finally {
      painter.dispose();
    }
  }

  // Balance the two lines at a directory boundary. If the whole path
  // cannot fit, keep the drive and the folders closest to the destination.
  static String _wrap(String parent, TextPainter painter, double width) {
    if (painter.width <= width || parent.isEmpty) return parent;
    var split = 0;
    var best = double.infinity;
    var suffix = parent.length;
    for (final match in _separator.allMatches(parent)) {
      final offset = painter
          .getOffsetForCaret(TextPosition(offset: match.end), Rect.zero)
          .dx;
      final remaining = painter.width - offset;
      if (remaining > width) continue;
      suffix = math.min(suffix, match.end);
      if (offset > width) break;
      final difference = (remaining - offset).abs();
      if (difference < best) {
        best = difference;
        split = match.end;
      }
    }
    if (split > 0) return parent.replaceRange(split, split, '\n');
    final root = parent.substring(0, parent.indexOf(_separator) + 1);
    if (suffix == root.length) return '$root\n';
    return '$root…${parent[suffix - 1]}\n${parent.substring(suffix)}';
  }
}

class _MoveList extends StatelessWidget {
  const _MoveList({
    required this.layout,
    required this.folders,
    required this.drop,
    required this.labels,
    required this.onScroll,
    required this.onCancel,
  });

  final _MoveListLayout layout;
  final List<VideoMoveDestination> folders;
  final _Drop drop;
  final VideoRecycleArea labels;
  final ValueChanged<int> onScroll;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = drop.first;
    final end = first + layout.rows;
    final selected = drop.folder;
    final track = layout.rowHeight * layout.rows - 8;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: theme.surfaceSecondary,
        shadows: theme.cardShadow,
        shape: BeveledRectangleBorder(
          side: BorderSide(color: theme.accentColor.withValues(alpha: .75)),
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(13),
            bottomLeft: Radius.circular(13),
            topLeft: Radius.circular(6),
            bottomRight: Radius.circular(6),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          children: [
            Container(
              height: layout.header,
              padding: const EdgeInsets.only(left: 6, right: 2),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: theme.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          labels.moveLabel,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: theme.textColorPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (layout.canScroll) ...[
                    const Gap(4),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '${first + 1}–$end / ${folders.length}',
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.textColorSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Gap(8),
                    _arrow(theme, -1, first > 0),
                    const Gap(4),
                    _arrow(theme, 1, end < folders.length),
                  ],
                  const Gap(6),
                  Semantics(
                    button: true,
                    label: labels.cancelLabel,
                    onTap: onCancel,
                    excludeSemantics: true,
                    child: GestureDetector(
                      onTap: onCancel,
                      child: Container(
                        height: 24,
                        width: 32,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: theme.surfaceTertiary,
                          border: Border.all(color: theme.border),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Esc',
                            style: TextStyle(
                              fontSize: 11,
                              color: theme.textColorSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Gap(6),
            Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      for (var i = first; i < end; i++)
                        _folder(theme, folders[i], folders[i] == selected),
                    ],
                  ),
                ),
                if (layout.canScroll) ...[
                  const Gap(6),
                  Container(
                    width: 3,
                    height: track,
                    color: theme.border,
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: track * first / folders.length,
                          height: track * layout.rows / folders.length,
                          child: ColoredBox(color: theme.accentColor),
                        ),
                      ],
                    ),
                  ),
                  const Gap(2),
                ],
              ],
            ),
            const Gap(6),
          ],
        ),
      ),
    );
  }

  Widget _arrow(ThemeData theme, int step, bool enabled) => Semantics(
    label: step < 0 ? labels.previousFoldersLabel : labels.nextFoldersLabel,
    child: RippleIcon(
      size: 16,
      padding: 5,
      borderRadius: BorderRadius.circular(5),
      background: drop.step == step
          ? theme.accentSubtle
          : theme.surfaceTertiary,
      onTap: enabled ? () => onScroll(step) : null,
      iconWidget: RotatedBox(
        quarterTurns: step < 0 ? 2 : 0,
        child: PunkIcon(
          PunkGlyph.chevronDown,
          size: 15,
          color: drop.step == step
              ? theme.colorScheme.secondary
              : theme.accentColor,
        ),
      ),
    ),
  );

  Widget _folder(ThemeData theme, VideoMoveDestination item, bool active) {
    final color = theme.colorScheme.secondary;
    final drive = RegExp(r'^[A-Za-z]:').stringMatch(item._label);
    return Semantics(
      container: true,
      selected: active,
      label: item.name,
      value: item._label,
      excludeSemantics: true,
      child: Container(
        height: layout.rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: active ? color.withValues(alpha: .13) : null,
          border: Border.all(color: active ? color : Colors.transparent),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(
          children: [
            PunkIcon(
              PunkGlyph.folderOpen,
              size: 17,
              color: active ? color : theme.accentColor,
            ),
            const Gap(9),
            Expanded(
              child: Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: active ? color : theme.textColorPrimary,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
            const Gap(6),
            if (active)
              PunkIcon(PunkGlyph.check, size: 15, color: color)
            else if (drive != null)
              Text(
                drive,
                style: TextStyle(
                  fontSize: 12,
                  color: theme.textColorSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
