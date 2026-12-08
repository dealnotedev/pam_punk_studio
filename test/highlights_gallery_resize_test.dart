import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/highlights_gallery.dart';

void main() {
  testWidgets('resizing keeps the already decoded highlight cover on screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final folder = Directory.systemTemp.createTempSync(
      'pam-punk-studio-gallery-',
    );
    addTearDown(() => folder.deleteSync(recursive: true));
    final video = File.fromUri(folder.uri.resolve('Clíp.mp4'));
    video.writeAsBytesSync([1]);
    video.setLastModifiedSync(
      DateTime.now().subtract(const Duration(minutes: 1)),
    );
    final cover = File('assets/listener_ui/ic_play_white_16dp.png').absolute;
    var coverRequests = 0;

    final image = find.byType(Image);
    final rawImage = find.descendant(
      of: image,
      matching: find.byType(RawImage),
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: HighlightsGallery(
              initialFolder: folder.path,
              showGrid: true,
              loadCover: (_) async {
                coverRequests++;
                return cover;
              },
              onOpen: (_) {},
            ),
          ),
        ),
      );
      for (var attempt = 0; attempt < 100; attempt++) {
        if (rawImage.evaluate().isNotEmpty &&
            tester.widget<RawImage>(rawImage).image != null) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });

    final provider = tester.widget<Image>(image).image;
    final decoded = tester.widget<RawImage>(rawImage).image;
    expect(decoded, isNotNull);
    expect(coverRequests, 1);

    for (final width in [801.0, 802.0, 855.0, 480.0, 800.0]) {
      tester.view.physicalSize = Size(width, 600);
      await tester.pump();
      expect(
        tester.widget<RawImage>(rawImage).image,
        decoded,
        reason: 'the visible cover changed during resize to width $width',
      );
      expect(tester.widget<Image>(image).image, provider);
      expect(coverRequests, 1);
    }
  });
}
