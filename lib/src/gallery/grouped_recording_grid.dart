import 'package:flutter/rendering.dart'
    show SliverConstraints, SliverGridGeometry, SliverGridLayout;
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';
import 'gallery_section_header.dart';
import 'gameplay_recording_library.dart';
import 'library_section.dart';

/// Keep a single lazy list, even for libraries with hundreds of dates.
/// Separate SliverGrids would build at least one cover for every group.
class GroupedRecordingGrid extends StatefulWidget {
  const GroupedRecordingGrid({
    super.key,
    required this.gridKey,
    required this.contentWidth,
    required this.groups,
    required this.narrow,
    required this.section,
    required this.columns,
    required this.gap,
    required this.rowHeight,
    required this.padding,
    required this.buildCard,
  });

  final Key gridKey;
  final double contentWidth;
  final bool narrow;
  final List<List<GameplayRecordingClip>> groups;
  final LibrarySection section;
  final int columns;
  final double gap;
  final double rowHeight;
  final EdgeInsets padding;
  final Widget Function(
    BuildContext,
    GameplayRecordingClip, {
    required bool gameInHeading,
  })
  buildCard;

  @override
  State<GroupedRecordingGrid> createState() => _GroupedRecordingGridState();
}

class _GroupedRecordingGridState extends State<GroupedRecordingGrid> {
  static const _countGap = 9.0;
  static const _titleHeight = 1.35;

  // A session can wrap to two lines. Cache natural widths so window resizes
  // only need to compare those widths against the space left by the count.
  final _widths = <(String, TextStyle), double>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _widths.clear();
  }

  @override
  void didUpdateWidget(GroupedRecordingGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.groups != oldWidget.groups) _widths.clear();
  }

  double _width(String text, TextStyle style) => _widths.putIfAbsent(
    (text, style),
    () => TextPainter.computeWidth(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.localeOf(context),
      maxLines: 1,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final GroupedRecordingGrid(:narrow, :gap, :columns) = widget;
    final sessions = widget.section == LibrarySection.sessions;
    final theme = Theme.of(context);
    final headingSize = narrow ? 14.0 : 18.0;
    final titleStyle = TextStyle(
      color: theme.textColorPrimary,
      fontSize: headingSize,
      height: _titleHeight,
      fontWeight: FontWeight.w700,
    );
    final countStyle = TextStyle(
      color: theme.textColorSecondary,
      fontSize: narrow ? 12 : 14,
    );
    final showIcon = !narrow && widget.contentWidth > 380;
    final firstHeadingTop = narrow ? 2.0 : 6.0;
    EdgeInsets headingPadding(int clipOffset) => EdgeInsets.only(
      top: clipOffset == 0 ? firstHeadingTop : 16,
      bottom: GallerySectionHeader.cardGap,
    );
    final lineHeight =
        (MediaQuery.textScalerOf(context).scale(headingSize) * _titleHeight)
            .ceilToDouble();
    String count(int length) => context.l10n.clipTagFilterCount(length);
    final gamesInHeading = <List<GameplayRecordingClip>>{};
    final rows =
        <({List<GameplayRecordingClip> group, int start, int offset})>[];
    var clipOffset = 0;
    final offsets = <double>[0];
    for (final group in widget.groups) {
      if (!sessions &&
          showIcon &&
          widget.contentWidth > 680 &&
          group.first.game.isNotEmpty &&
          group.every((clip) => clip.game == group.first.game)) {
        gamesInHeading.add(group);
      }
      rows.add((group: group, start: -1, offset: clipOffset));
      var height = lineHeight;
      if (sessions) {
        final countWidth = narrow
            ? 0.0
            : _countGap + _width(count(group.length), countStyle);
        if (_width(_title(group), titleStyle) +
                countWidth +
                (showIcon ? 30 : 0) >
            widget.contentWidth) {
          height += lineHeight;
        }
      }
      offsets.add(offsets.last + height + headingPadding(clipOffset).vertical);
      for (int i = 0; i < group.length; i += columns) {
        rows.add((group: group, start: i, offset: clipOffset));
        offsets.add(offsets.last + widget.rowHeight + gap);
      }
      clipOffset += group.length;
    }
    return SliverPadding(
      padding: widget.padding,
      sliver: SliverGrid.builder(
        key: widget.gridKey,
        gridDelegate: _RowDelegate(offsets),
        addSemanticIndexes: false,
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final (:group, :start, :offset) = rows[index];
          final showGame = gamesInHeading.contains(group);
          if (start < 0) {
            return Padding(
              padding: headingPadding(offset),
              child: Align(
                alignment: AlignmentDirectional.bottomStart,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (showIcon) ...[
                            PunkIcon(
                              sessions ? PunkGlyph.speedTime : PunkGlyph.recent,
                              size: 19,
                              color: theme.accentColor,
                            ),
                            const Gap(11),
                          ],
                          Flexible(
                            child: Semantics(
                              header: true,
                              child: Text(
                                _title(group),
                                maxLines: sessions ? 2 : 1,
                                overflow: TextOverflow.ellipsis,
                                style: titleStyle,
                              ),
                            ),
                          ),
                          if (!narrow || !sessions) ...[
                            const Gap(_countGap),
                            Text(count(group.length), style: countStyle),
                          ],
                        ],
                      ),
                    ),
                    if (showGame) ...[
                      const Gap(16),
                      Flexible(
                        child: Text(
                          group.first.game,
                          textAlign: TextAlign.end,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: countStyle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          return Padding(
            padding: EdgeInsets.only(bottom: gap),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < columns; i++) ...[
                  if (i > 0) Gap(gap),
                  Expanded(
                    child: start + i < group.length
                        ? IndexedSemantics(
                            index: offset + start + i,
                            child: widget.buildCard(
                              context,
                              group[start + i],
                              gameInHeading: sessions || showGame,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  String _title(List<GameplayRecordingClip> group) {
    final byCreation = widget.section.usesCreationDate;
    final l10n = context.l10n;
    final last = (byCreation ? group.first.created : group.first.modified)
        .toLocal();
    final first = (byCreation ? group.last.created : group.last.modified)
        .toLocal();
    final now = DateTime.now();
    String date(DateTime value) {
      if (DateUtils.isSameDay(value, now)) return l10n.libraryToday;
      final yesterday = DateTime(now.year, now.month, now.day - 1);
      if (DateUtils.isSameDay(value, yesterday)) return l10n.libraryYesterday;
      return MaterialLocalizations.of(context).formatShortDate(value);
    }

    String time(DateTime value) =>
        TimeOfDay.fromDateTime(value).format(context);
    return widget.section == LibrarySection.sessions
        ? [
            if (group.first.game.isNotEmpty) group.first.game,
            date(first),
            if (group.length == 1)
              time(first)
            else
              '${time(first)} – ${DateUtils.isSameDay(first, last) ? '' : '${date(last)} '}${time(last)}',
          ].join(' · ')
        : date(first);
  }
}

/// Give the viewport exact bounds for off-screen rows. This lets a jump to a
/// distant selection skip the thumbnails above it, even across date headers.
class _RowDelegate extends SliverGridDelegate {
  const _RowDelegate(this.offsets);
  final List<double> offsets;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) =>
      _RowLayout(offsets, constraints.crossAxisExtent);

  @override
  bool shouldRelayout(_RowDelegate oldDelegate) =>
      offsets != oldDelegate.offsets;
}

class _RowLayout extends SliverGridLayout {
  const _RowLayout(this.offsets, this.width);
  final List<double> offsets;
  final double width;

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) {
    var low = 0;
    var high = offsets.length - 1;
    while (high - low > 1) {
      final mid = (low + high) ~/ 2;
      if (offsets[mid] <= scrollOffset) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return low;
  }

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) =>
      getMinChildIndexForScrollOffset(scrollOffset);

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) => SliverGridGeometry(
    scrollOffset: offsets[index],
    crossAxisOffset: 0,
    mainAxisExtent: offsets[index + 1] - offsets[index],
    crossAxisExtent: width,
  );

  @override
  double computeMaxScrollOffset(int childCount) => offsets[childCount];
}
