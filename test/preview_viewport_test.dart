import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/preview_viewport.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';

void main() {
  testWidgets(
    'a square-cornered outline sits outside the crop on solid margins',
    (tester) async {
      const key = ValueKey('player');
      for (final sideBars in [true, false]) {
        final size = sideBars ? const Size(320, 160) : const Size(160, 320);
        for (final left in [true, false]) {
          await tester.pumpWidget(
            Center(
              child: RepaintBoundary(
                key: key,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: SizedBox.fromSize(
                    size: size,
                    child: ColoredBox(
                      color: Colors.black,
                      child: PreviewViewport(
                        available: size,
                        sourceSize: (width: 400, height: 200),
                        crop: VideoCrop.square.positioned(left ? 0 : 1, .5),
                        frameColor: Themes.dark.buttonColorPrimary,
                        child: const Row(
                          textDirection: TextDirection.ltr,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: ColoredBox(color: Color(0xFFFF0000)),
                            ),
                            Expanded(
                              child: ColoredBox(color: Color(0xFF0000FF)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(find.byType(Row), findsOneWidget);
          final player = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(key),
          );
          final bytes = await tester.runAsync(() async {
            final image = await player.toImage();
            try {
              return (await image.toByteData())!;
            } finally {
              image.dispose();
            }
          });
          int index(int x, int y) => (y * player.size.width.toInt() + x) * 4;
          final xs = sideBars ? [83, 248] : [3, 168];
          final ys = sideBars ? [3, 168] : [83, 248];
          for (final x in xs) {
            for (final y in ys) {
              expect(bytes!.getUint32(index(x, y)), 0xD6FA58FF);
            }
          }
          int channel(int distance, int color) {
            final x = sideBars ? distance : 80;
            final y = sideBars ? 80 : distance;
            return bytes!.getUint8(index(x + 6, y + 6) + color);
          }

          final visible = left ? 0 : 2;
          final hidden = left ? 2 : 0;
          for (final background in [0, 76, 78, 79, 240, 241, 243, 319]) {
            expect(channel(background, visible), 0);
            expect(channel(background, hidden), 0);
          }
          for (final outline in [77, 242]) {
            expect(channel(outline, visible), greaterThan(32));
            expect(channel(outline, hidden), greaterThan(32));
          }
          for (final inside in [80, 160, 239]) {
            expect(channel(inside, visible), 255);
            expect(channel(inside, hidden), 0);
          }
        }
      }
    },
  );

  testWidgets('the effect input excludes bars and cropped source pixels', (
    tester,
  ) async {
    const filter = ValueKey('filter');
    const video = ValueKey('texture');
    Future<void> show(VideoCrop? crop) => tester.pumpWidget(
      Center(
        child: PreviewViewport(
          available: const Size(600, 536),
          sourceSize: (width: 3840, height: 2160),
          crop: crop,
          filter: (child) => SizedBox.expand(key: filter, child: child),
          child: const SizedBox.expand(key: video),
        ),
      ),
    );
    await show(null);
    final element = tester.element(find.byKey(video));
    expect(tester.getSize(find.byKey(filter)), const Size(600, 337.5));
    await show(VideoCrop.vertical);
    expect(tester.getSize(find.byKey(filter)), const Size(301.5, 536));
    expect(tester.getSize(find.byKey(video)), const Size(960, 540));
    expect(tester.element(find.byKey(video)), same(element));
  });

  testWidgets('moving a crop shifts the source under a fixed effect canvas', (
    tester,
  ) async {
    const video = ValueKey('source');
    const filter = ValueKey('effect');
    Future<void> show(VideoCrop crop) => tester.pumpWidget(
      Center(
        child: PreviewViewport(
          available: const Size(600, 536),
          sourceSize: (width: 3840, height: 2160),
          crop: crop,
          filter: (child) => SizedBox.expand(key: filter, child: child),
          child: const SizedBox.expand(key: video),
        ),
      ),
    );
    await show(VideoCrop.vertical);
    final surface = find.byKey(video);
    final original = tester.getRect(surface);
    final visible = tester.getRect(find.byKey(filter));
    await show(VideoCrop.vertical.positioned(1, 0));
    expect(tester.getRect(find.byKey(filter)), visible);
    expect(tester.getRect(surface).centerRight, visible.centerRight);
    // 2634 * .25 rounds to source pixel 659 before scaling by 1/4.
    await show(VideoCrop.vertical.positioned(.25, .75));
    expect(
      visible.topLeft - tester.getTopLeft(surface),
      const Offset(164.75, 2),
    );
    await show(VideoCrop.vertical);
    expect(tester.getRect(surface), original);
  });

  testWidgets('previews clip the same centered pixels as export', (
    tester,
  ) async {
    const player = Size(600, 536);
    const video = ValueKey('video');
    var taps = 0;
    Future<void> show(VideoCrop? crop) => tester.pumpWidget(
      Center(
        child: SizedBox.fromSize(
          size: player,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: PreviewViewport(
              available: player,
              sourceSize: (width: 3840, height: 2160),
              crop: crop,
              child: const SizedBox.expand(key: video),
            ),
          ),
        ),
      ),
    );

    await show(null);
    final surface = find.byKey(video);
    final element = tester.element(surface);
    final bounds = tester.getRect(surface);
    expect(bounds.size, player);

    await show(VideoCrop.vertical);
    // The 1206 x 2144 crop fits this player at one quarter scale.
    expect(tester.getRect(surface).center, bounds.center);
    expect(tester.getSize(surface), const Size(960, 540));
    final visible = tester.getRect(find.byType(ClipRect));
    expect(visible.center, bounds.center);
    expect(visible.size, const Size(301.5, 536));
    await tester.tapAt(bounds.centerLeft + const Offset(8, 0));
    expect(taps, 1);

    await show(VideoCrop.square);
    final square = tester.getRect(find.byType(ClipRect));
    expect(square.center, bounds.center);
    expect(square.size, const Size.square(536));
    expect(tester.getRect(surface).center, bounds.center);
    expect(tester.getSize(surface).width, closeTo(536 * 16 / 9, 0.001));
    expect(tester.getSize(surface).height, 536);
    expect(tester.element(surface), same(element));

    await show(null);
    expect(tester.getRect(surface), bounds);
    expect(tester.element(surface), same(element));
  });
}
