import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/export/encoding_artwork.dart';
import 'package:pam_punk_studio/src/export/encoding_effect.dart';
import 'package:pam_punk_studio/src/export/encoding_puzzle.dart';
import 'package:pam_punk_studio/src/export/export_session.dart';
import 'package:pam_punk_studio/src/media/timeline_thumbnails.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

void main() {
  final readers = <String, EncodingFrameReader?>{
    'no frame reader': null,
    'a pending first read': (_, _) => Completer<Uint8List?>().future,
    'a failed read': (_, _) async => throw StateError('Read failed'),
    'a missing frame': (_, _) async => null,
    'an undecodable frame': (_, _) async => Uint8List(3),
  };
  for (final reader in readers.entries) {
    testWidgets('reserves frame space with ${reader.key}', (tester) async {
      await tester.pumpWidget(_effect(reader.value, 1));
      await tester.runAsync(() => pumpEventQueue());
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 2),
      );

      expect(find.text('FFmpeg'), findsNothing);
      expect(find.byType(EncodingArtwork), findsNothing);
      expect(find.text('Encoding video'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      final bar = tester.widget<PunkProgressBar>(find.byType(PunkProgressBar));
      expect(bar.value, .5);
      final panel = tester.getRect(find.byType(EncodingEffect));
      final status = tester.getTopLeft(find.text('Encoding video'));
      expect(status.dy - panel.top, greaterThanOrEqualTo(200));
    });
  }

  testWidgets('only placed puzzle pieces reveal the source frame', (
    tester,
  ) async {
    final capture = GlobalKey();
    Future<Uint8List> render(Color color, double progress) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(color, BlendMode.src);
      final picture = recorder.endRecording();
      final frame = picture.toImageSync(160, 90);
      picture.dispose();
      addTearDown(frame.dispose);
      await tester.pumpWidget(
        Center(
          child: SizedBox(
            width: 160,
            height: 90,
            child: RepaintBoundary(
              key: capture,
              child: EncodingPuzzle(
                key: ObjectKey(frame),
                frame: frame,
                seed: 42,
                progress: progress,
                motion: false,
              ),
            ),
          ),
        ),
      );
      return (await _pixels(tester, capture))!;
    }

    final empty = await render(Colors.black, 0);
    expect(await render(Colors.white, 0), empty);
    final background = Uint32List.sublistView(empty).toSet();
    expect(background, hasLength(1));

    // A single piece and its tabs fit within two cell widths and heights.
    final one = Uint32List.sublistView(await render(Colors.white, 1 / 32));
    final changed = [
      for (final (i, pixel) in one.indexed)
        if (pixel != background.single) i,
    ];
    expect(changed, isNotEmpty);
    expect(changed.map((i) => i % 160).toSet().length, lessThan(40));
    expect(changed.map((i) => i ~/ 160).toSet().length, lessThan(45));

    final black = await render(Colors.black, .5);
    final white = await render(Colors.white, .5);
    // At each cell center, a missing piece has zero contrast across frames.
    final centers = [
      for (final y in [11, 33, 56, 78])
        for (var x = 10; x < 160; x += 20) (y * 160 + x) * 4,
    ];
    expect(
      centers.map((i) => white[i] - black[i]),
      unorderedEquals([...List.filled(16, 0), ...List.filled(16, 255)]),
    );
  });

  testWidgets('a puzzle piece lands without another progress update', (
    tester,
  ) async {
    final frame = _frame(160, 90);
    addTearDown(frame.dispose);
    final capture = GlobalKey();
    Future<void> show(double progress, {bool motion = true}) =>
        tester.pumpWidget(
          _artwork(capture, frame, EncodingStyle.puzzle, progress, motion),
        );

    await show(0);
    await tester.pumpAndSettle();
    final empty = await _pixels(tester, capture);
    await show(.04);
    await tester.pump(const Duration(milliseconds: 100));
    final flying = await _pixels(tester, capture);
    await tester.pumpAndSettle();
    final landed = await _pixels(tester, capture);
    expect(flying, isNot(equals(empty)));
    expect(flying, isNot(equals(landed)));
    expect(landed, isNot(equals(empty)));

    // Both updates earn one piece on this 32-piece board.
    await show(.05);
    await tester.pumpAndSettle();
    expect(await _pixels(tester, capture), landed);
    await show(.04, motion: false);
    await tester.pumpAndSettle();
    expect(await _pixels(tester, capture), landed);
  });

  for (final style in EncodingStyle.values) {
    testWidgets(
      '${style.name} fully restores a portrait and a landscape frame',
      (tester) async {
        for (final (width, height) in [(160, 90), (90, 160)]) {
          final frame = _frame(width, height);
          addTearDown(frame.dispose);
          final capture = GlobalKey();
          Future<Uint8List?> render(double progress) async {
            await tester.pumpWidget(
              _artwork(capture, frame, style, progress, width > height),
            );
            await tester.pumpAndSettle();
            return _pixels(tester, capture);
          }

          final original = await tester.runAsync(
            () async => (await frame.toByteData())!.buffer.asUint8List(),
          );
          final initial = await render(0);
          final middle = await render(.53);
          expect(initial, isNot(equals(middle)));
          expect(middle, isNot(equals(original)));
          expect(await render(1), original);
        }
      },
    );
  }

  testWidgets('each attempt keeps one still and gets a different effect', (
    tester,
  ) async {
    final source = _frame(96, 54);
    addTearDown(source.dispose);
    final png = (await tester.runAsync(
      () async =>
          (await source.toByteData(format: ui.ImageByteFormat.png))!.buffer
              .asUint8List(),
    ))!;
    final reads = <int>[];
    Future<Uint8List?> read(
      int attempt,
      ThumbnailCancellation cancellation,
    ) async {
      reads.add(attempt);
      return png;
    }

    final attempts = List.generate(EncodingStyle.values.length, (i) => i + 1);
    final styles = <EncodingStyle>{};
    final images = <ui.Image>[];
    final artwork = find.byType(EncodingArtwork);
    Rect? initialBounds;
    for (final i in attempts) {
      await tester.pumpWidget(_effect(read, i, progress: 0));
      initialBounds ??= tester.getRect(find.byType(EncodingEffect));
      expect(tester.getRect(find.byType(EncodingEffect)), initialBounds);
      // Native image decoding finishes outside the widget test clock.
      for (var n = 0; n < 100 && artwork.evaluate().isEmpty; n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      final start = tester.widget<EncodingArtwork>(artwork);
      expect(tester.getRect(find.byType(EncodingEffect)), initialBounds);
      images.add(start.frame);
      styles.add(start.style);
      expect(start.progress, 0);
      await tester.pumpWidget(_effect(read, i, progress: .7));
      await tester.pumpAndSettle();
      final secondPass = tester.widget<EncodingArtwork>(artwork);
      expect(secondPass.frame, same(start.frame));
      expect(secondPass.style, start.style);
      expect(secondPass.progress, .7);
    }
    expect(reads, attempts);
    expect(styles, unorderedEquals(EncodingStyle.values));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(images.every((image) => image.debugDisposed), isTrue);
  });

  testWidgets(
    'a retry supersedes an unfinished read and cancel stops the next one',
    (tester) async {
      final requests = <ThumbnailCancellation>[];
      final reads = <Completer<Uint8List?>>[];
      Future<Uint8List?> read(int attempt, ThumbnailCancellation cancellation) {
        requests.add(cancellation);
        final response = Completer<Uint8List?>();
        reads.add(response);
        return response.future;
      }

      Future<void> show(int attempt, {bool stopping = false}) =>
          tester.pumpWidget(_effect(read, attempt, stopping: stopping));
      await show(1);
      await show(1);
      expect(reads, hasLength(1));
      await show(2);
      expect(requests.first.isCancelled, isTrue);
      expect(requests.last.isCancelled, isFalse);
      reads.first.complete(Uint8List(3));
      await show(2, stopping: true);
      expect(requests.last.isCancelled, isTrue);
      expect(reads, hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
      reads.last.complete(Uint8List(3));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}

Widget _artwork(
  GlobalKey capture,
  ui.Image frame,
  EncodingStyle style,
  double progress,
  bool motion,
) => Center(
  child: SizedBox(
    width: frame.width.toDouble(),
    height: frame.height.toDouble(),
    child: RepaintBoundary(
      key: capture,
      child: EncodingArtwork(
        key: ObjectKey(frame),
        frame: frame,
        style: style,
        progress: progress,
        motion: motion,
      ),
    ),
  ),
);

Future<Uint8List?> _pixels(WidgetTester tester, GlobalKey capture) {
  final boundary =
      capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return tester.runAsync(() async {
    final output = await boundary.toImage();
    try {
      return (await output.toByteData())!.buffer.asUint8List();
    } finally {
      output.dispose();
    }
  });
}

Widget _effect(
  EncodingFrameReader? read,
  int attempt, {
  bool stopping = false,
  double progress = .25,
}) => MaterialApp(
  home: Material(
    child: Center(
      child: EncodingEffect(
        progress: .5,
        percentage: '50%',
        status: 'Encoding video',
        semanticsLabel: 'Conversion progress',
        stopping: stopping,
        attempt: attempt,
        attemptProgress: progress,
        aspectRatio: 16 / 9,
        readFrame: read,
      ),
    ),
  ),
);

ui.Image _frame(int width, int height) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final rect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        rect.bottomRight,
        const [Color(0xFF1A176C), Color(0xFFFF7957), Color(0xFF68FFDC)],
        const [0, .5, 1],
      ),
  );
  canvas.drawCircle(rect.center, 24, Paint()..color = const Color(0xFFFBF59E));
  final picture = recorder.endRecording();
  final image = picture.toImageSync(width, height);
  picture.dispose();
  return image;
}
