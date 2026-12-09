import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderBox, RenderParagraph, RenderStack;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/app/ui/video_recycle_drag.dart';

void main() {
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
  FocusNode? firstTileFocus,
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
          Positioned(
            top: 25,
            left: 25,
            child: _tile(
              'Cliffside run',
              onOpen,
              onRecycle,
              focusNode: firstTileFocus,
            ),
          ),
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
}) => VideoRecycleSource(
  name: name,
  preview: ColoredBox(key: ValueKey('$name preview'), color: Colors.deepPurple),
  onRecycle: onRecycle,
  child: InkWell(
    key: ValueKey('$name tile'),
    focusNode: focusNode,
    onTap: onOpen ?? () {},
    child: SizedBox(width: 150, height: 82, child: Center(child: Text(name))),
  ),
);
