import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/editor/preview_viewport.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';

void main() {
  testWidgets('the effect input excludes bars and cropped source pixels', (
    tester,
  ) async {
    const filter = ValueKey('filter');
    const video = ValueKey('texture');
    Future<void> show(TikTokCrop? crop) => tester.pumpWidget(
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
    await show(TikTokCrop.vertical);
    expect(tester.getSize(find.byKey(filter)), const Size(301.5, 536));
    expect(tester.getSize(find.byKey(video)), const Size(960, 540));
    expect(tester.element(find.byKey(video)), same(element));
  });

  testWidgets('TikTok previews clip the same centered pixels as export', (
    tester,
  ) async {
    const player = Size(600, 536);
    const video = ValueKey('video');
    var taps = 0;
    Future<void> show(TikTokCrop? crop) => tester.pumpWidget(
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

    await show(TikTokCrop.vertical);
    // The 1206 x 2144 crop fits this player at one quarter scale.
    expect(tester.getRect(surface).center, bounds.center);
    expect(tester.getSize(surface), const Size(960, 540));
    final visible = tester.getRect(find.byType(ClipRect));
    expect(visible.center, bounds.center);
    expect(visible.size, const Size(301.5, 536));
    await tester.tapAt(bounds.centerLeft + const Offset(8, 0));
    expect(taps, 1);

    await show(TikTokCrop.square);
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
