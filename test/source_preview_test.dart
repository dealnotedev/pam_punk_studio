import 'dart:async';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/preview_resolution.dart';
import 'package:pam_punk_studio/src/editor/source_preview.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _wide = VideoInfo(
  path: 'wide.mp4',
  duration: Duration(seconds: 10),
  hasAudio: true,
  frameSize: (width: 3840, height: 2160),
  averageFrameRate: 60,
);
const _portrait = VideoInfo(
  path: 'rotated.mp4',
  duration: Duration(seconds: 10),
  hasAudio: false,
  frameSize: (width: 2160, height: 3840),
  rotation: 90,
);
const _settle = Duration(milliseconds: 200);

void main() {
  late StreamController<bool> playback;
  late ValueNotifier<Rect?> rect;
  late SourcePreview preview;
  late List<PreviewSize?> changes;
  late List<bool> pressure;
  late int redraws;
  int? drops;
  Completer<void>? resizeGate;
  bool clamp = false;
  int lostRequests = 0;

  void update({
    VideoInfo? video = _wide,
    int? edge = 960,
    bool playing = true,
    bool visible = true,
    bool adaptive = false,
  }) => preview.update(
    video,
    longEdge: edge,
    playing: playing,
    visible: visible,
    adaptive: adaptive,
  );

  // Register the playback listener inside the test's simulated clock.
  void bind() {
    playback = StreamController<bool>.broadcast(sync: true);
    rect = ValueNotifier<Rect?>(null);
    changes = [];
    pressure = [];
    redraws = 0;
    resizeGate = null;
    drops = 0;
    clamp = false;
    lostRequests = 0;
    preview = SourcePreview.withOutput(
      rect: rect,
      playing: playback.stream,
      resize: (size) async {
        changes.add(size);
        if (size == null) return;
        if (lostRequests > 0) {
          lostRequests--;
          return;
        }
        await resizeGate?.future;
        rect.value = Rect.fromLTWH(
          0,
          0,
          clamp ? size.width.clamp(0, 1920).toDouble() : size.width.toDouble(),
          clamp
              ? size.height.clamp(0, 1080).toDouble()
              : size.height.toDouble(),
        );
      },
      redraw: () async => redraws++,
      drops: () async => drops,
      onPressure: pressure.add,
    );
  }

  tearDown(() async {
    preview.dispose();
    rect.dispose();
    await playback.close();
  });

  testWidgets('pause redraws the source and play restores the newest limit', (
    tester,
  ) async {
    bind();
    update();
    update(edge: 1920);
    await tester.pump(_settle);
    expect(changes, [(width: 1920, height: 1080)]);
    playback.add(false);
    await tester.pump(_settle);
    expect(changes.last, _wide.frameSize);
    expect(redraws, 1);

    update(edge: 1280, playing: false);
    await tester.pump(_settle);
    expect(changes.length, 2);
    playback.add(true);
    await tester.pump(_settle);
    expect(changes.last, (width: 1280, height: 720));
    expect(redraws, 1);
  });

  testWidgets('outstanding changes collapse to the newest source and size', (
    tester,
  ) async {
    bind();
    resizeGate = Completer<void>();
    update();
    await tester.pump(_settle);
    update(edge: 1920);
    update(video: _portrait, edge: 2560);
    await tester.pump(_settle);
    expect(changes.length, 1);
    resizeGate!.complete();
    await tester.pump(_settle);
    expect(changes, [(width: 960, height: 540), (width: 1440, height: 2560)]);
    update(video: _portrait, edge: null);
    await tester.pump(_settle);
    expect(changes.last, _portrait.frameSize);
  });

  testWidgets('recover if media_kit replaces a limited texture on clip open', (
    tester,
  ) async {
    bind();
    update();
    await tester.pump(_settle);
    rect.value = const Rect.fromLTWH(0, 0, 3840, 2160);
    await tester.pump(_settle);
    expect(changes, [
      (width: 960, height: 540),
      null,
      (width: 960, height: 540),
    ]);
    update(visible: false);
    rect.value = const Rect.fromLTWH(0, 0, 3840, 2160);
    await tester.pump(_settle);
    expect(changes.length, 3);
  });

  testWidgets('a late native reset during the first retry is recovered', (
    tester,
  ) async {
    bind();
    rect.value = const Rect.fromLTWH(0, 0, 3840, 2160);
    lostRequests = 2;
    update();
    await tester.pump(const Duration(seconds: 1));
    expect(rect.value, const Rect.fromLTWH(0, 0, 960, 540));
    expect(changes.length, 5);
  });

  testWidgets('the Windows software renderer retains portrait aspect', (
    tester,
  ) async {
    bind();
    clamp = true;
    update(video: _portrait, playing: false);
    await tester.pump(const Duration(seconds: 1));
    expect(changes.last, (width: 608, height: 1080));
    expect(changes.length, 5);
  });

  testWidgets('only active Auto playback reports drop pressure and recovery', (
    tester,
  ) async {
    bind();
    const second = Duration(seconds: 1);
    update(adaptive: true);
    await tester.pump(_settle);
    drops = 4;
    await tester.pump(second);
    drops = 5;
    await tester.pump(second);
    expect(pressure, [true, false]);
    drops = 0;
    await tester.pump(second);
    drops = null;
    await tester.pump(second);
    update(visible: false, adaptive: true);
    await tester.pump(second);
    update(adaptive: false);
    await tester.pump(second);
    expect(pressure, [true, false]);
  });
}
