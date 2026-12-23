import 'dart:io';
import 'dart:math' as math;

import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';

import 'scene.dart';

void check(bool pass, String message) {
  if (!pass) throw StateError(message);
}

void main() {
  const source = (width: 3840, height: 2160);
  const at = 1729003;
  final original = Scene(at, at + 2000000, VideoCrop.vertical, []);
  final inserted = original.cheer('one', at);
  final changed = inserted.replace(
    inserted.layers.last.edit(content: 'NEW PLAN', x: .65, y: .3, aspect: 4),
  );
  final history = [original, inserted, changed];
  final restored = Scene.load(changed.save());
  check(restored.save() == changed.save(), 'Round trip through JSON');
  check(
    restored.layers.first.id == 'one/burst' &&
        restored.layers.last.content == 'NEW PLAN',
    'Edited group',
  );
  history.removeLast();
  check(history.last.layers.last.content == 'I HAVE A PLAN', 'Undo edit');
  history.removeLast();
  check(history.last.layers.isEmpty, 'Undo group');
  try {
    inserted.cheer('one', at);
    throw StateError('Reused group ID');
  } on ArgumentError {
    // Expected.
  }
  try {
    Scene.load('{"version":2}');
    throw StateError('Unknown versions must not overwrite a scene');
  } on FormatException {
    // Expected.
  }

  ExportPlan plan(VideoCrop? crop, double fps) => ExportPlan.forTikTok(
    duration: const Duration(seconds: 2),
    frameSize: source,
    frameRate: fps,
    hasAudio: true,
    crop: crop,
  )!;

  final vertical = plan(inserted.crop, 60);
  final canvas = CanvasBox.fit(vertical, 600, 536);
  check(
    vertical.width == 1080 &&
        vertical.height == 1920 &&
        canvas.left == 149.25 &&
        canvas.width == 301.5 &&
        canvas.anchor(300, 268) == (x: .5, y: .5),
    'UHD 9:16 center',
  );
  check(canvas.anchor(149.24, 268) == null, 'Outside vertical viewport');
  check(
    canvas.sourcePoint(149.25, 0, source, VideoCrop.vertical) ==
        (x: 1317.0, y: 8.0),
    'Odd crop offset',
  );
  final shifted = VideoCrop.vertical.positioned(.25, 1);
  final moved = Scene(at, at + 2000000, shifted, []);
  check(Scene.load(moved.save()).crop == shifted, 'Save crop position');
  check(
    canvas.sourcePoint(149.25, 0, source, shifted) == (x: 659.0, y: 8.0),
    'Horizontal panning keeps the vertical rounding margin centered',
  );
  final wide = CanvasBox.fit(plan(null, 60), 600, 536);
  check(
    wide.height == 337.5 && wide.anchor(300, 90) == null,
    'Widescreen letterbox',
  );
  final square = CanvasBox.fit(plan(VideoCrop.square, 60), 600, 536);
  check(square.left == 32 && square.width == 536, 'Square 1:1 crop');
  final grid = FrameGrid(vertical.frameRateArgument);
  final sampler = Sampler(inserted, canvas, grid);
  check(
    sampler.frame(5).length == 1 &&
        sampler.frame(6).length == 2 &&
        sampler.frame(65).length == 2 &&
        sampler.frame(66).length == 1 &&
        sampler.frame(72).isEmpty,
    'Half-open start and end',
  );
  final first = sampler.frame(6);
  final burst = sampler.frame(25).first;
  check(
    canvas.hit(sampler.frame(25), burst.x, burst.y)?.id == 'one/caption',
    'Topmost visible child',
  );
  final line = first.last;
  // These points distinguish a rotated rectangle from its bounding box.
  final dx = .46 * line.width;
  check(
    canvas.hit(
          first,
          line.x - dx * math.cos(line.angle),
          line.y - dx * math.sin(line.angle),
        ) ==
        line.layer,
    'Rotate inside',
  );
  check(canvas.hit(first, line.x - dx, line.y) == null, 'Rotate outside');
  final trimmed = Scene(
    at + 100000,
    at + 600000,
    inserted.crop,
    inserted.layers,
  );
  final trimmedSampler = Sampler(trimmed, canvas, grid);
  check(
    trimmedSampler.frame(0).first == first.first &&
        trimmedSampler.frame(0).last == first.last,
    'Trim preserves animation',
  );

  var checks = 0;
  for (final fps in [
    24.0,
    30.0,
    60.0,
    24000 / 1001,
    30000 / 1001,
    60000 / 1001,
  ]) {
    final output = plan(inserted.crop, fps);
    final ticks = FrameGrid(output.frameRateArgument);
    final screen = Sampler(inserted, canvas, ticks, indexed: true);
    final export = Sampler(
      inserted,
      CanvasBox.fit(output, output.width.toDouble(), output.height.toDouble()),
      ticks,
    );
    final scale = output.width / canvas.width;
    const durationUs = 2000000;
    final count = ticks.frameCount(durationUs);
    check(
      ticks.previewFrame(-1, durationUs) == 0 &&
          ticks.previewFrame(durationUs, durationUs) == count - 1,
      'Selection bounds',
    );
    for (var i = count - 1; i >= 0; i--) {
      final stamp = ticks.ptsUs(i);
      check(
        ticks.previewFrame(stamp, durationUs) == i &&
            ticks.previewFrame(stamp - 1, durationUs, fromPlayer: true) == i &&
            (i == 0 || ticks.previewFrame(stamp - 1, durationUs) == i - 1),
        'Tick boundary at $fps frame $i',
      );
      final shown = screen.preview(at + stamp);
      final encoded = export.frame(i);
      check(shown.length == encoded.length, 'Visibility');
      for (final (j, d) in shown.indexed) {
        final e = encoded[j];
        check(
          d.layer == e.layer &&
              d.angle == e.angle &&
              ((d.x - canvas.left) * scale - e.x).abs() < 1e-8 &&
              ((d.y - canvas.top) * scale - e.y).abs() < 1e-8 &&
              (d.width * scale - e.width).abs() < 1e-8,
          'Transform mismatch',
        );
      }
      checks++;
    }
    const late = 215000;
    final next = stepTimelineFrame(
      Duration(microseconds: ticks.ptsUs(late)),
      fps,
      1,
    );
    check(ticks.ptsUs(late + 1) == next.inMicroseconds, 'Late frame step');
  }
  stdout.writeln(
    'PASS  $checks video ticks, 6 rates, timing, crop, hit tests, '
    'preset, undo and JSON',
  );
}
