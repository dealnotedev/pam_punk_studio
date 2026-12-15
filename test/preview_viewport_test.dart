import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/editor/preview_viewport.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';

void main() {
  testWidgets('applied crops meet the plain preview background on every side', (
    tester,
  ) async {
    const key = ValueKey('player');
    for (final size in [const Size(320, 160), const Size(160, 320)]) {
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: key,
            child: ColoredBox(
              color: PreviewViewport.backgroundColor,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: SizedBox.fromSize(
                  size: size,
                  child: PreviewViewport(
                    available: size,
                    sourceSize: (width: 400, height: 200),
                    crop: VideoCrop.square,
                    child: const ColoredBox(color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final player = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(key),
      );
      await tester.runAsync(() async {
        final image = await player.toImage();
        try {
          final pixels = (await image.toByteData())!;
          final cx = image.width ~/ 2;
          final cy = image.height ~/ 2;
          int pixel(int x, int y) =>
              pixels.getUint32((y * image.width + x) * 4);

          // The square is 160 pixels across, centered in either orientation.
          for (final sign in [-1, 1]) {
            for (var distance = 78; distance < 86; distance++) {
              final offset = sign < 0 ? -distance - 1 : distance;
              final expected = distance < 80 ? 0xFFFFFFFF : 0x040406FF;
              expect(pixel(cx + offset, cy), expected);
              expect(pixel(cx, cy + offset), expected);
            }
          }
        } finally {
          image.dispose();
        }
      });
    }
  });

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
