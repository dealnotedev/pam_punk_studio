import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/gallery/library_section.dart';
import 'package:pam_punk_studio/src/gallery/library_sidebar.dart';
import 'package:pam_punk_studio/src/platform/windows/disk_space.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import 'punk_glyph_finder.dart';

void main() {
  testWidgets('Library shows counts and anchors Sources below the list', (
    tester,
  ) async {
    final selections = <LibrarySection>[];
    await tester.pumpWidget(_sidebar(selections.add));
    expect(find.text('LIBRARY'), findsOneWidget);
    expect(find.text('New recordings'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scroll.position.maxScrollExtent, 0);
    expect(tester.getCenter(find.text('Sources')).dy, greaterThan(550));
    await tester.tap(find.text('New recordings'));
    await tester.tap(find.text('Sources'));
    expect(selections, [LibrarySection.unseen, LibrarySection.sources]);
  });

  testWidgets('Compact icons retain names, counts and keyboard activation', (
    tester,
  ) async {
    final selections = <LibrarySection>[];
    await tester.pumpWidget(_sidebar(selections.add, compact: true));
    expect(find.text('New recordings'), findsNothing);
    expect(find.byType(Tooltip), findsNothing);
    for (final count in ['12', '4', '8', '5', '6', '3']) {
      expect(find.text(count).hitTestable(), findsOneWidget);
    }
    expect(find.text('2'), findsNothing);
    expect(find.byType(PunkIcon), findsNWidgets(7));
    expect(find.bySemanticsLabel('New recordings'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.tap(find.text('4'));
    await tester.tap(find.bySemanticsLabel('Projects'));
    await tester.tap(findPunkGlyph(PunkGlyph.upload));
    await tester.tap(findPunkGlyph(PunkGlyph.folderOpen));
    expect(selections, [
      LibrarySection.all,
      LibrarySection.unseen,
      LibrarySection.projects,
      LibrarySection.exports,
      LibrarySection.sources,
    ]);
  });

  testWidgets('Compact icons and badges form two centered columns', (
    tester,
  ) async {
    for (final total in [30, 10000]) {
      await tester.pumpWidget(
        _sidebar(
          (_) {},
          compact: true,
          total: total,
          selected: LibrarySection.unseen,
        ),
      );
      final rail = tester.getRect(find.byType(LibrarySidebar));
      final iconX = tester.getCenter(findPunkGlyph(PunkGlyph.recent)).dx;
      final badgeX = tester.getCenter(find.text('4')).dx;
      for (final (glyph, label) in [
        (PunkGlyph.videoLibrary, '$total'),
        (PunkGlyph.recent, '4'),
        (PunkGlyph.favorite, '8'),
        (PunkGlyph.speedTime, '5'),
        (PunkGlyph.layers, '6'),
        (PunkGlyph.upload, '3'),
      ]) {
        final icon = tester.getRect(findPunkGlyph(glyph));
        final badge = tester.getRect(
          find
              .ancestor(
                of: find.text(label),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        expect(icon.center.dx, iconX);
        expect(badge.center.dx, badgeX);
        expect(badge.center.dy, icon.center.dy);
        expect(badge.left, greaterThan(icon.right));
        expect(icon.left - rail.left, rail.right - badge.right);
      }
      expect(
        tester.getCenter(findPunkGlyph(PunkGlyph.folderOpen)).dx,
        rail.center.dx,
      );
    }
  });

  testWidgets('Search has no menu item and clears the selected button', (
    tester,
  ) async {
    await tester.pumpWidget(_sidebar((_) {}, selected: LibrarySection.search));
    expect(findPunkGlyph(PunkGlyph.search), findsNothing);
    expect(find.text('Search'), findsNothing);
    final selectedButtons = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.selected == true,
    );
    expect(selectedButtons, findsNothing);
    await tester.pumpWidget(_sidebar((_) {}));
    expect(selectedButtons, findsOneWidget);
  });

  testWidgets('Compact badges fit large counts and announce the full number', (
    tester,
  ) async {
    for (final (count, label) in [(10000, '10000'), (120000, '120K')]) {
      await tester.pumpWidget(
        _sidebar((_) {}, compact: true, scale: 2, total: count),
      );
      expect(find.text(label).hitTestable(), findsOneWidget);
      final button = find.bySemanticsLabel('All recordings');
      expect(tester.getSemantics(button).value, '$count');
      final bounds = tester.getRect(button);
      final badge = tester.getRect(find.text(label));
      expect(badge.right, lessThanOrEqualTo(bounds.right));
    }
  });

  testWidgets('Sources remains reachable in a short, enlarged window', (
    tester,
  ) async {
    final selections = <LibrarySection>[];
    await tester.pumpWidget(_sidebar(selections.add, height: 240, scale: 2));
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    await tester.ensureVisible(find.text('Sources'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sources'));
    expect(selections, [LibrarySection.sources]);
  });

  testWidgets('The sidebar stops scrolling as soon as the text fits', (
    tester,
  ) async {
    final selections = <LibrarySection>[];
    await tester.pumpWidget(_sidebar(selections.add, height: 400, scale: 3));
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    await tester.ensureVisible(find.text('Sources'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_sidebar(selections.add, height: 400));
    await tester.pumpAndSettle();
    expect(scroll.position.maxScrollExtent, 0);
    expect(scroll.position.pixels, 0);
    expect(find.text('Sources').hitTestable(), findsOneWidget);
  });

  testWidgets('Storage refreshes when the window resumes', (tester) async {
    await tester.pumpWidget(
      _sidebar((_) {}, storagePath: Directory.current.path),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isWindows);

  test('Windows reports available space for the current directory', () {
    final space = diskSpace(Directory.current);
    if (!Platform.isWindows) {
      expect(space, isNull);
      return;
    }
    expect(space!.totalBytes, isPositive);
    expect(space.availableBytes, inInclusiveRange(0, space.totalBytes));
  });
}

Widget _sidebar(
  ValueChanged<LibrarySection> onSelected, {
  bool compact = false,
  double height = 600,
  double scale = 1,
  String? storagePath,
  int total = 12,
  LibrarySection selected = LibrarySection.all,
}) => MaterialApp(
  theme: Themes.dark,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: SizedBox(
        width: compact ? 96 : 248,
        height: height,
        child: LibrarySidebar(
          selected: selected,
          onSelected: onSelected,
          counts: {
            LibrarySection.all: total,
            LibrarySection.unseen: 4,
            LibrarySection.sessions: 5,
            LibrarySection.rated: 8,
            LibrarySection.projects: 6,
            LibrarySection.exports: 3,
            LibrarySection.sources: 2,
          },
          storagePath: storagePath,
          compact: compact,
        ),
      ),
    ),
  ),
);
