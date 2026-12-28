import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderBox, RenderParagraph, RenderStack;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/app/ui/video_recycle_drag.dart';

void main() {
  for (final sourceCorner in const [
    Alignment.topLeft,
    Alignment.topRight,
    Alignment.bottomLeft,
    Alignment.bottomRight,
  ]) {
    testWidgets('dragging from $sourceCorner keeps three distinct corners', (
      tester,
    ) async {
      const window = Size(960, 640);
      await tester.binding.setSurfaceSize(window);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final folders = _folders(30);
      await _pumpArea(
        tester,
        firstTileAlignment: sourceCorner,
        onRecycle: () async => fail('Unexpected recycle'),
        destinations: folders,
        onMove: (_) async => fail('Unexpected move'),
      );
      final drag = await _pickUp(tester);
      final list = _overlayBounds(tester, 'Move to');
      final bin = _overlayBounds(tester, 'Recycle Bin');
      final listCorner = -sourceCorner;
      final binCorner = Alignment(sourceCorner.x, -sourceCorner.y);
      expect(
        (listCorner.withinRect(list) - listCorner.alongSize(window)).distance,
        lessThan(32),
      );
      expect(
        (binCorner.withinRect(bin) - binCorner.alongSize(window)).distance,
        lessThan(32),
      );
      expect(find.text('1–9 / 30'), findsOneWidget);
      expect(find.textContaining('D:/Clips/'), findsNothing);

      await drag.moveTo(_folderBounds(tester, folders[3].name).center);
      await tester.pumpAndSettle();
      final path = tester.getRect(find.text(folders[3].path));
      if (listCorner.y > 0) {
        expect(path.bottom, lessThan(list.top));
      } else {
        expect(path.top, greaterThan(list.bottom));
      }
      expect(_overlayBounds(tester, 'Move to'), list);
      expect(_overlayBounds(tester, 'Recycle Bin'), bin);
      await drag.moveTo(bin.center);
      await tester.pumpAndSettle();
      expect(find.textContaining('D:/Clips/'), findsNothing);
      expect(_overlayBounds(tester, 'Move to'), list);
      expect(_overlayBounds(tester, 'Release to recycle'), bin);
      await drag.cancel();
      await tester.pumpAndSettle();
    });
  }

  for (final window in const [Size(960, 640), Size(480, 420)]) {
    testWidgets('masked paths fit without moving folder rows at $window', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(window);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const displayPath = r'C:\Users\[User]\AppData\Local\Temp\Highlights';
      const folder = VideoMoveDestination(
        name: 'Highlights',
        path: r'C:\Users\Alex\AppData\Local\Temp\Highlights',
        displayPath: displayPath,
      );
      final others = _folders(12);
      await _pumpArea(
        tester,
        onRecycle: () async => fail('Unexpected recycle'),
        destinations: [folder, ...others],
        onMove: (_) async => fail('Unexpected move'),
      );
      final drag = await _pickUp(tester);
      final list = _overlayBounds(tester, 'Move to');
      final first = _folderBounds(tester, folder.name);
      final second = _folderBounds(tester, others.first.name);
      final path = window.width == 960
          ? find.text(displayPath)
          : find.byWidgetPredicate(
              (widget) =>
                  widget is Text &&
                  widget.textSpan?.toPlainText().replaceAll('\n', '') ==
                      displayPath,
              description: 'the complete masked path across lines',
            );
      expect(path, findsNothing);
      expect(tester.getRect(find.text('Esc')).bottom, lessThan(first.top));

      await drag.moveTo(first.center);
      await tester.pumpAndSettle();
      expect(path, findsOneWidget);
      expect(find.textContaining('Alex', findRichText: true), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Alex')), findsNothing);
      final bounds = tester.getRect(path);
      expect(bounds.intersect(Offset.zero & window), bounds);
      expect(bounds.overlaps(list), isFalse);
      expect(_folderBounds(tester, folder.name), first);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: path, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      if (window.width == 960) {
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: displayPath.length),
        );
        expect(boxes.first.bottom, greaterThan(boxes.last.top));
      } else {
        final lines = paragraph.text.toPlainText().split('\n');
        expect(lines.length, lessThanOrEqualTo(2));
        if (lines.length == 2) expect(lines.first, endsWith('\\'));
      }

      await drag.moveTo(second.center);
      await tester.pumpAndSettle();
      expect(path, findsNothing);
      expect(find.text(others.first.path), findsOneWidget);
      expect(_overlayBounds(tester, 'Move to'), list);
      expect(_folderBounds(tester, others.first.name), second);
      await drag.cancel();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('very long paths retain the drive and destination on screen', (
    tester,
  ) async {
    const size = Size(480, 420);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final nested = List.filled(24, 'Recording sessions').join('\\');
    final displayPath = 'E:\\Users\\[User]\\$nested\\Finals\\Highlights';
    final folder = VideoMoveDestination(
      name: 'NVIDIA Highlights',
      path: displayPath.replaceFirst('[User]', 'Alex'),
      displayPath: displayPath,
    );
    await _pumpArea(
      tester,
      onRecycle: () async => fail('Unexpected recycle'),
      onMove: (_) async => fail('Unexpected move'),
      destinations: [folder, ..._folders(12)],
    );
    final drag = await _pickUp(tester);
    await drag.moveTo(_folderBounds(tester, folder.name).center);
    await tester.pumpAndSettle();
    final path = find.byWidgetPredicate(
      (widget) => widget is Text && widget.semanticsLabel == displayPath,
    );
    final text = tester.widget<Text>(path).textSpan!.toPlainText();
    expect(text, startsWith('E:\\…\\\n'));
    expect(text, endsWith(r'Finals\Highlights'));
    expect(find.bySemanticsLabel(RegExp('Alex')), findsNothing);
    final banner = _overlayBounds(tester, text);
    expect(banner.intersect(Offset.zero & size), banner);
    expect(banner.overlaps(_overlayBounds(tester, 'Recycle Bin')), isFalse);
    expect(banner.overlaps(_overlayBounds(tester, 'Move to')), isFalse);
    await drag.moveTo(tester.getCenter(find.text('Esc')));
    await tester.pump();
    expect(path, findsNothing);
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('Move to'), findsNothing);
  });

  testWidgets('the edge of the lifted card selects and moves to a folder', (
    tester,
  ) async {
    final moves = <VideoMoveDestination>[];
    var recycled = 0;
    const folder = VideoMoveDestination(
      name: 'Highlights',
      path: r'C:\Users\Alex\Highlights',
      displayPath: r'C:\Users\[User]\Highlights',
    );
    await _pumpArea(
      tester,
      onRecycle: () async => recycled++,
      destinations: const [folder],
      onMove: (item) async => moves.add(item),
    );
    final drag = await _pickUp(tester);
    final row = _folderBounds(tester, folder.name);
    expect(row.center.dx, greaterThan(tester.getCenter(_liftedCard).dx));
    final width = tester.getSize(_liftedCard).width;
    final outside = Offset(row.left - width / 2 - 1, row.center.dy);
    await drag.moveTo(outside);
    await tester.pump();
    expect(find.text(folder.displayPath!), findsNothing);
    final graze = outside + const Offset(2, 0);
    expect(row.contains(graze), isFalse);
    await drag.moveTo(graze);
    await tester.pump();
    expect(tester.getRect(_liftedCard).overlaps(row), isTrue);
    expect(find.text(folder.displayPath!), findsOneWidget);
    expect(find.text(folder.path), findsNothing);
    await drag.up();
    await tester.pump();
    expect(moves, [folder]);
    expect(recycled, 0);
    expect(find.text('Move to'), findsNothing);
  });

  testWidgets(
    'overlapping multiple folders selects the nearest full row and stays stable on ties',
    (tester) async {
      final folders = _folders(9);
      final moves = <VideoMoveDestination>[];
      await _pumpArea(
        tester,
        onRecycle: () async => fail('Unexpected recycle'),
        destinations: folders,
        onMove: (item) async => moves.add(item),
      );
      final drag = await _pickUp(tester);
      final row = _folderBounds(tester, folders[3].name);
      await drag.moveTo(row.center);
      await tester.pump();
      expect(
        tester
            .getRect(_liftedCard)
            .overlaps(_folderBounds(tester, folders[2].name)),
        isTrue,
      );
      expect(find.text(folders[3].path), findsOneWidget);
      expect(find.text(folders[2].path), findsNothing);
      await drag.moveTo(row.topCenter);
      await tester.pump();
      expect(find.text(folders[3].path), findsOneWidget);
      await drag.moveBy(const Offset(0, -1));
      await tester.pump();
      expect(find.text(folders[2].path), findsOneWidget);
      await drag.up();
      await tester.pump();
      expect(moves, [folders[2]]);
    },
  );

  testWidgets(
    'the wheel scrolls under the held card and rechecks its destination',
    (tester) async {
      final folders = _folders(30);
      final moves = <VideoMoveDestination>[];
      await _pumpArea(
        tester,
        onRecycle: () async => fail('Unexpected recycle'),
        destinations: folders,
        onMove: (item) async => moves.add(item),
      );
      final drag = await _pickUp(tester);
      final row = _folderBounds(tester, folders[3].name);
      final bin = tester.getCenter(find.text('Recycle Bin'));
      await drag.moveTo(row.center);
      await tester.pump();
      expect(find.text('1–9 / 30'), findsOneWidget);
      expect(find.text(folders[3].path), findsOneWidget);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: row.center,
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pump();
      expect(find.text('2–10 / 30'), findsOneWidget);
      expect(find.text(folders[4].path), findsOneWidget);
      expect(tester.getCenter(find.text('Recycle Bin')), bin);
      await drag.up();
      await tester.pump();
      expect(moves, [folders[4]]);
    },
  );

  testWidgets('hovering a page arrow scrolls without accepting a drop', (
    tester,
  ) async {
    await _pumpArea(
      tester,
      onRecycle: () async => fail('Unexpected recycle'),
      destinations: _folders(30),
      onMove: (_) async => fail('Unexpected move'),
    );
    final drag = await _pickUp(tester);
    await drag.moveTo(tester.getCenter(find.bySemanticsLabel('More folders')));
    await tester.pump(const Duration(milliseconds: 410));
    expect(find.text('1–9 / 30'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('2–10 / 30'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 170));
    expect(find.text('3–11 / 30'), findsOneWidget);
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('Move to'), findsNothing);
  });

  testWidgets(
    'small drags and Escape do not move a clip, Delete only asks to recycle',
    (tester) async {
      var recycled = 0;
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final folders = _folders(12);
      await _pumpArea(
        tester,
        onRecycle: () async => recycled++,
        destinations: folders,
        onMove: (_) async => fail('Unexpected move'),
        firstTileFocus: focus,
      );
      final first = await _pickUp(tester);
      await first.up();
      await tester.pumpAndSettle();
      final second = await _pickUp(tester);
      await second.moveTo(_folderBounds(tester, folders.first.name).center);
      await tester.pump();
      expect(find.text(folders.first.path), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await second.up();
      await tester.pumpAndSettle();
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(find.text('Move to'), findsNothing);
      expect(find.text('Recycle Bin'), findsOneWidget);
      expect(recycled, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(recycled, 1);
    },
  );

  testWidgets(
    'the list fits at the minimum window size without taking the bin drop',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(480, 420));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var recycled = 0;
      await _pumpArea(
        tester,
        onRecycle: () async => recycled++,
        destinations: _folders(30),
        onMove: (_) async => fail('Unexpected move'),
      );
      final drag = await _pickUp(tester);
      final binBounds = _overlayBounds(tester, 'Recycle Bin');
      final list = _overlayBounds(tester, 'Move to');
      final tile = tester.getRect(
        find.byKey(const ValueKey('Cliffside run tile')),
      );
      final card = tester.getRect(_liftedCard);
      for (final target in [list, binBounds]) {
        expect(target.overlaps(tile), isFalse);
        expect(target.overlaps(card), isFalse);
      }
      expect(find.textContaining('D:/Clips/'), findsNothing);
      for (final folder in _folders(30)) {
        if (find.text(folder.name).evaluate().isEmpty) continue;
        final row = _folderBounds(tester, folder.name);
        expect(
          binBounds.left - row.right >= card.width ||
              row.left - binBounds.right >= card.width ||
              binBounds.top - row.bottom >= card.height ||
              row.top - binBounds.bottom >= card.height,
          isTrue,
          reason: 'A single card should never touch a folder and the bin.',
        );
      }
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: list.center,
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pump();
      expect(find.text('Folder 0'), findsNothing);
      expect(find.text('Folder 1'), findsOneWidget);
      expect(_overlayBounds(tester, 'Move to'), list);
      await drag.moveTo(binBounds.center);
      await tester.pumpAndSettle();
      expect(find.text('Release to recycle'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(recycled, 1);
    },
  );

  testWidgets(
    'a central pickup in a short window leaves room to start dragging',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(480, 420));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pumpArea(
        tester,
        firstTileAlignment: const Alignment(.34, .25),
        onRecycle: () async => fail('Unexpected recycle'),
        destinations: _folders(30),
        onMove: (_) async => fail('Unexpected move'),
      );
      final tile = find.byKey(const ValueKey('Cliffside run tile'));
      final drag = await tester.startGesture(
        tester.getCenter(tile),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(0, 30));
      await tester.pumpAndSettle();
      expect(find.text('Folder 1'), findsOneWidget);
      expect(find.text('Recycle Bin'), findsOneWidget);
      expect(find.textContaining('D:/Clips/'), findsNothing);
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.text('Move to'), findsNothing);
    },
  );

  testWidgets('overlapping the bin opens it and tints the clip above it', (
    tester,
  ) async {
    var recycled = 0;
    await _pumpArea(tester, onRecycle: () async => recycled++);

    final tile = find.byKey(const ValueKey('Cliffside run tile'));
    final preview = find.byKey(const ValueKey('Cliffside run preview'));
    final card = find.ancestor(of: preview, matching: find.byType(Container));
    final tint = find.ancestor(
      of: preview,
      matching: find.byType(ColorFiltered),
    );
    final closed = find.text('Recycle Bin');
    final open = find.text('Release to recycle');
    final bin = find.ancestor(
      of: closed,
      matching: find.byType(AnimatedContainer),
    );
    final start = tester.getCenter(tile);
    final drag = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    const movement = Offset(30, 0);
    await drag.moveBy(movement);
    await tester.pumpAndSettle();

    final binBounds = tester.getRect(bin);
    final cardBounds = tester.getRect(card);
    final reach = cardBounds.right - (start.dx + movement.dx);
    final gap = Offset(binBounds.left - reach - 1, binBounds.center.dy);
    final overlap = gap + const Offset(2, 0);
    final previewBranch = _branchInStack(
      tester.renderObject<RenderBox>(preview),
    );
    final binBranch = _branchInStack(tester.renderObject<RenderBox>(bin));
    expect(previewBranch.parent, same(binBranch.parent));
    expect(
      (previewBranch.parent! as RenderStack).lastChild,
      same(previewBranch),
    );

    final error = Themes.dark.colorScheme.error;
    final activeTint = ColorFilter.mode(
      error.withValues(alpha: 0.36),
      BlendMode.srcATop,
    );
    final clearTint = anyOf(
      const ColorFilter.mode(Colors.transparent, BlendMode.srcATop),
      ColorFilter.mode(error.withValues(alpha: 0), BlendMode.srcATop),
    );

    await drag.moveTo(gap);
    await tester.pumpAndSettle();
    expect(tester.getRect(card).overlaps(binBounds), isFalse);
    expect(closed, findsOneWidget);
    expect(tester.widget<ColorFiltered>(tint).colorFilter, clearTint);

    expect(binBounds.contains(overlap), isFalse);
    await drag.moveTo(overlap);
    await tester.pumpAndSettle();
    expect(tester.getRect(card).overlaps(binBounds), isTrue);
    expect(open, findsOneWidget);
    expect(tester.widget<ColorFiltered>(tint).colorFilter, activeTint);

    await drag.moveTo(gap);
    await tester.pumpAndSettle();
    expect(closed, findsOneWidget);
    expect(tester.widget<ColorFiltered>(tint).colorFilter, clearTint);

    await drag.moveTo(overlap);
    await tester.pumpAndSettle();
    await drag.up();
    await tester.pumpAndSettle();
    expect(recycled, 1);
    expect(preview, findsNothing);
  });

  testWidgets('the grabbed point stays under the cursor over the bin', (
    tester,
  ) async {
    await _pumpArea(tester, onRecycle: () async {});

    final tile = find.byKey(const ValueKey('Cliffside run tile'));
    final tileRect = tester.getRect(tile);
    final preview = find.ancestor(
      of: find.byKey(const ValueKey('Cliffside run preview')),
      matching: find.byType(Container),
    );
    const grabFraction = Offset(0.2, 0.75);
    final grabPoint =
        tileRect.topLeft +
        Offset(
          tileRect.width * grabFraction.dx,
          tileRect.height * grabFraction.dy,
        );
    final drag = await tester.startGesture(
      grabPoint,
      kind: PointerDeviceKind.mouse,
    );
    const movement = Offset(80, 90);
    await drag.moveBy(movement);
    await tester.pumpAndSettle();
    final initialPreview = tester.getRect(preview);
    final expectedAnchor = Offset(
      initialPreview.width * grabFraction.dx,
      initialPreview.height * grabFraction.dy,
    );
    final initialAnchor = grabPoint + movement - initialPreview.topLeft;

    final binPoint = tester.getCenter(find.text('Recycle Bin'));
    await drag.moveTo(binPoint);
    await tester.pumpAndSettle();
    expect(find.text('Release to recycle'), findsOneWidget);
    final previewOverBin = tester.getRect(preview);
    final anchorOverBin = binPoint - previewOverBin.topLeft;

    await drag.cancel();
    await tester.pumpAndSettle();
    expect(
      [initialAnchor, anchorOverBin],
      [
        within<Offset>(distance: 0.01, from: expectedAnchor),
        within<Offset>(distance: 0.01, from: expectedAnchor),
      ],
    );
  });

  testWidgets('the bin label renders without the fallback underline', (
    tester,
  ) async {
    await _pumpArea(tester, onRecycle: () async {});

    final tile = find.byKey(const ValueKey('Cliffside run tile'));
    final drag = await tester.startGesture(
      tester.getCenter(tile),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(30, 0));
    await tester.pumpAndSettle();

    TextDecoration? decoration(String label) => tester
        .renderObject<RenderParagraph>(find.text(label))
        .text
        .style
        ?.decoration;

    final closedDecoration = decoration('Recycle Bin');
    await drag.moveTo(tester.getCenter(find.text('Recycle Bin')));
    await tester.pumpAndSettle();
    final openDecoration = decoration('Release to recycle');
    await drag.cancel();
    await tester.pumpAndSettle();

    expect(closedDecoration, anyOf(isNull, TextDecoration.none));
    expect(openDecoration, anyOf(isNull, TextDecoration.none));
  });

  testWidgets('mouse pickup keeps the bin fixed until the open bin is used', (
    tester,
  ) async {
    var opened = 0;
    var recycled = 0;
    await _pumpArea(
      tester,
      onOpen: () => opened++,
      onRecycle: () async => recycled++,
    );

    final first = find.byKey(const ValueKey('Cliffside run tile'));
    await tester.tap(first);
    expect(opened, 1);
    expect(find.text('Recycle Bin'), findsNothing);

    final smallMove = await tester.startGesture(
      tester.getCenter(first),
      kind: PointerDeviceKind.mouse,
    );
    await smallMove.moveBy(const Offset(6, 0));
    await tester.pump();
    expect(find.text('Recycle Bin'), findsNothing);
    await smallMove.cancel();

    final gesture = await tester.startGesture(
      tester.getCenter(first),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();

    final bin = find.text('Recycle Bin');
    final binPosition = tester.getCenter(bin);
    expect(binPosition.dx, greaterThan(400));
    expect(binPosition.dy, greaterThan(300));

    await gesture.moveTo(binPosition);
    await tester.pumpAndSettle();
    expect(find.text('Release to recycle'), findsOneWidget);

    await gesture.moveTo(tester.getCenter(first));
    await tester.pumpAndSettle();
    expect(tester.getCenter(bin), binPosition);
    expect(find.text('Release to recycle'), findsNothing);
    await gesture.up();
    await tester.pump();
    expect(recycled, 0);
    expect(opened, 1);
    expect(bin, findsNothing);

    final second = find.byKey(const ValueKey('Night circuit tile'));
    final secondGesture = await tester.startGesture(
      tester.getCenter(second),
      kind: PointerDeviceKind.mouse,
    );
    await secondGesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    final otherCorner = tester.getCenter(bin);
    expect(otherCorner.dx, lessThan(400));
    expect(otherCorner.dy, lessThan(300));
    await secondGesture.moveTo(otherCorner);
    await tester.pumpAndSettle();
    expect(find.text('Release to recycle'), findsOneWidget);
    await secondGesture.up();
    await tester.pump();
    expect(recycled, 1);
    expect(opened, 1);
    expect(bin, findsNothing);
  });

  testWidgets('Escape cancels, and keyboard pickup requires confirmation', (
    tester,
  ) async {
    var recycled = 0;
    final tileFocus = FocusNode();
    addTearDown(tileFocus.dispose);
    await _pumpArea(
      tester,
      onRecycle: () async => recycled++,
      firstTileFocus: tileFocus,
    );
    final tile = find.byKey(const ValueKey('Cliffside run tile'));
    final bin = find.text('Recycle Bin');

    final drag = await tester.startGesture(
      tester.getCenter(tile),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(30, 0));
    await tester.pumpAndSettle();
    final target = tester.getCenter(bin);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(bin, findsNothing);
    await drag.moveTo(target);
    await drag.up();
    expect(recycled, 0);

    final cancelled = await tester.startGesture(
      tester.getCenter(tile),
      kind: PointerDeviceKind.mouse,
    );
    await cancelled.moveBy(const Offset(30, 0));
    await tester.pumpAndSettle();
    await cancelled.moveTo(tester.getCenter(bin));
    await tester.pumpAndSettle();
    expect(find.text('Release to recycle'), findsOneWidget);
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(bin, findsNothing);
    expect(recycled, 0);

    tileFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(bin, findsOneWidget);
    expect(recycled, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(recycled, 1);
    expect(bin, findsNothing);
  });
}

List<VideoMoveDestination> _folders(int count) => List.generate(
  count,
  (index) => VideoMoveDestination(
    name: 'Folder $index',
    path: 'D:/Clips/Folder $index',
  ),
);

Finder get _liftedCard => find.ancestor(
  of: find.byKey(const ValueKey('Cliffside run preview')),
  matching: find.byType(Container),
);

Rect _folderBounds(WidgetTester tester, String name) => tester.getRect(
  find.ancestor(of: find.text(name), matching: find.byType(Container)).first,
);

Rect _overlayBounds(WidgetTester tester, String label) {
  final box = _branchInStack(tester.renderObject<RenderBox>(find.text(label)));
  return box.localToGlobal(Offset.zero) & box.size;
}

Future<TestGesture> _pickUp(WidgetTester tester) async {
  final tile = find.byKey(const ValueKey('Cliffside run tile'));
  final drag = await tester.startGesture(
    tester.getCenter(tile),
    kind: PointerDeviceKind.mouse,
  );
  await drag.moveBy(const Offset(30, 0));
  await tester.pumpAndSettle();
  return drag;
}

RenderBox _branchInStack(RenderBox child) {
  while (child.parent is! RenderStack) {
    child = child.parent! as RenderBox;
  }
  return child;
}

Future<void> _pumpArea(
  WidgetTester tester, {
  VoidCallback? onOpen,
  required Future<void> Function() onRecycle,
  Iterable<VideoMoveDestination> destinations = const [],
  Future<void> Function(VideoMoveDestination)? onMove,
  FocusNode? firstTileFocus,
  Alignment firstTileAlignment = Alignment.topLeft,
}) => tester.pumpWidget(
  MaterialApp(
    theme: Themes.dark,
    builder: (context, child) => VideoRecycleArea(
      binLabel: 'Recycle Bin',
      releaseLabel: 'Release to recycle',
      child: child!,
    ),
    home: Scaffold(
      body: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.all(25),
            child: Align(
              alignment: firstTileAlignment,
              child: _tile(
                'Cliffside run',
                onOpen,
                onRecycle,
                focusNode: firstTileFocus,
                destinations: destinations,
                onMove: onMove,
              ),
            ),
          ),
          if (firstTileAlignment != Alignment.bottomRight)
            Positioned(
              bottom: 25,
              right: 25,
              child: _tile('Night circuit', onOpen, onRecycle),
            ),
        ],
      ),
    ),
  ),
);

Widget _tile(
  String name,
  VoidCallback? onOpen,
  Future<void> Function() onRecycle, {
  FocusNode? focusNode,
  Iterable<VideoMoveDestination> destinations = const [],
  Future<void> Function(VideoMoveDestination)? onMove,
}) => VideoRecycleSource(
  name: name,
  preview: ColoredBox(key: ValueKey('$name preview'), color: Colors.deepPurple),
  onRecycle: onRecycle,
  destinations: destinations,
  onMove: onMove,
  child: InkWell(
    key: ValueKey('$name tile'),
    focusNode: focusNode,
    onTap: onOpen ?? () {},
    child: SizedBox(width: 150, height: 82, child: Center(child: Text(name))),
  ),
);
