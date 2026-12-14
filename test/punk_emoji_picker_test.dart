import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/emoji_catalog.dart';
import 'package:pam_punk_studio/src/app/ui/punk_emoji_picker.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';

void main() {
  testWidgets('round emoji have antialiased edges at 150% display scale', (
    tester,
  ) async {
    const ratio = 1.5;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      final font = FontLoader(PunkEmojiPicker.fontFamily)
        ..addFont(
          rootBundle.load(
            'assets/fonts/noto_emoji/NotoColorEmoji_WindowsCompatible.ttf',
          ),
        );
      await font.load();
      await EmojiCatalog.load();
    });
    final key = GlobalKey();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          theme: Themes.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: PunkEmojiPicker(
                fieldFocus: focus,
                recent: const [],
                onSelected: (_) {},
                builder: (button) => Align(
                  heightFactor: 1,
                  alignment: Alignment.centerRight,
                  child: button,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Insert emoji'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Faces'));
    await tester.pumpAndSettle();
    final center =
        tester.getCenter(find.bySemanticsLabel('grinning face')) * ratio;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    final smoothEdges = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: ratio);
      try {
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        // On white, the blue channel falls from 255 to about 65 at the
        // yellow face. Scan both sides for intermediate coverage.
        var smooth = 0;
        for (var y = center.dy.round() - 10; y <= center.dy.round() + 10; y++) {
          for (final side in [-1, 1]) {
            for (var distance = 22; distance >= 8; distance--) {
              final x = center.dx.round() + side * distance;
              final blue = pixels.getUint8((y * image.width + x) * 4 + 2);
              if (blue >= 236) continue;
              if (blue > 84) smooth++;
              break;
            }
          }
        }
        return smooth;
      } finally {
        image.dispose();
      }
    });
    expect(
      smoothEdges,
      greaterThan(21),
      reason: 'Most of the 42 edges should be blended.',
    );
  });
}
