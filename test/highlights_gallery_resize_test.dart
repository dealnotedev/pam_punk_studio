import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/highlights_gallery.dart';

void main() {
  for (final showGrid in [true, false]) {
    final layout = showGrid ? 'grid' : 'sidebar';
    testWidgets(
      '$layout resizing keeps the decoded highlight cover on screen',
      (tester) => _testGalleryResize(tester, showGrid: showGrid),
    );
  }
}

Future<void> _testGalleryResize(
  WidgetTester tester, {
  required bool showGrid,
}) async {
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
  final cover = File.fromUri(folder.uri.resolve('cover.png'));
  cover.writeAsBytesSync(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAAXNSR0IArs4c6QAAAARnQU1BAACx'
      'jwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAAUSURBVBhXY2hgaPjPAAP/lzL8BwAk7gSjjjGe'
      'ywAAAABJRU5ErkJggg==',
    ),
  );
  var coverRequests = 0;
  var videoPickerRequests = 0;
  String? openedPath;
  final selection = ValueNotifier<String?>(video.path);
  addTearDown(selection.dispose);

  final image = find.byType(Image);
  final rawImage = find.descendant(of: image, matching: find.byType(RawImage));
  await tester.runAsync(() async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: showGrid ? 1 : 0.35,
              child: HighlightsGallery(
                initialFolder: folder.path,
                selection: selection,
                showGrid: showGrid,
                loadCover: (_) async {
                  coverRequests++;
                  return cover;
                },
                onOpen: (path) => openedPath = path,
                onPickVideo: () => videoPickerRequests++,
              ),
            ),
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
  final openVideo = find.byTooltip('Open video (Ctrl+O)');
  expect(openVideo, showGrid ? findsOneWidget : findsNothing);
  final card = find.byKey(ValueKey(video.path));
  final cardShell = find.descendant(
    of: card,
    matching: find.byWidgetPredicate(
      (widget) => widget is Material && widget.shape is RoundedRectangleBorder,
    ),
  );
  final selectionStripe = find.descendant(
    of: card,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Positioned &&
          widget.left == 0 &&
          widget.top == 0 &&
          widget.bottom == 0 &&
          widget.width != null &&
          widget.child is IgnorePointer,
    ),
  );
  expect(selectionStripe, findsOneWidget);
  final selectedShell = tester.widget<Material>(cardShell);
  expect((selectedShell.shape as RoundedRectangleBorder).side, BorderSide.none);
  selection.value = null;
  await tester.pump();
  expect(selectionStripe, findsNothing);
  final restingShell = tester.widget<Material>(cardShell);
  expect(restingShell.shape, selectedShell.shape);
  expect(restingShell.color, selectedShell.color);

  for (final width in [801.0, 802.0, 855.0, 480.0, 800.0]) {
    tester.view.physicalSize = Size(width, 600);
    await tester.pump();
    expect(
      tester.widget<RawImage>(rawImage).image,
      decoded,
      reason: 'the visible cover changed during resize to width $width',
    );
    final thumbnail = tester.widget<Image>(image);
    expect(thumbnail.image, provider);
    expect(thumbnail.fit, BoxFit.cover);
    final imageBounds = tester.getRect(image);
    final cardBounds = tester.getRect(cardShell);
    expect(imageBounds.size.aspectRatio, closeTo(16 / 9, 0.001));
    expect(imageBounds.topLeft, cardBounds.topLeft);
    expect(imageBounds.right, cardBounds.right);
    expect(coverRequests, 1);
  }

  for (var step = 0; step < (showGrid ? 4 : 3); step++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  expect(openedPath, video.path);
  if (showGrid) {
    await tester.tap(openVideo);
    expect(videoPickerRequests, 1);
  }
}
