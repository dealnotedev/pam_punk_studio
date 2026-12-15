import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_frame.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart';
import 'package:pam_punk_studio/src/media/video_effects.dart';

const _start = Duration(seconds: 1);
const _end = Duration(seconds: 2);
const _zoom = Caption(
  id: 1,
  text: 'Punch Zoom',
  effect: EffectKind.punchZoom,
  start: _start,
  end: _end,
  x: .3,
  y: .8,
);
const _sample = Duration(milliseconds: 1250);

void main() {
  test('the live and frozen export tracks agree for all effects in both orientations', () {
    final layers = <Caption>[];
    for (final aspect in [16 / 9, 9 / 16]) {
      for (final kind in EffectKind.values) {
        final layer = _zoom.copyWith(
          effect: kind,
          intensity: kind.defaultIntensity,
        );
        layers.add(layer);
        final track = EffectFrame.track(layers, aspect)!;
        layers.clear();
        final live = EffectFrame.sample([layer], _sample, aspect)!;
        expect(live.length, VideoEffects.uniformCount);
        expect(live.every((v) => v.isFinite), isTrue);
        expect(track.sample(_sample), live, reason: kind.name);
        expect(track.sample(_start - const Duration(microseconds: 1)), isNull);
        expect(track.sample(_start), isNotNull);
        expect(track.sample(_end), isNull);
      }
    }
  });

  test('muted effects and labels leave the ordinary export path intact', () {
    final layers = [
      _zoom.copyWith(bypassed: true),
      _zoom.copyWith(intensity: 0),
      const Caption(id: 2, text: 'Text', start: _start, end: _end),
    ];
    expect(EffectFrame.track(layers, 1), isNull);
    expect(EffectFrame.sample(layers, _sample, 1), isNull);
  });

  test(
    'brief effects share a frame without displacing active effects',
    () async {
      final work = await Directory.systemTemp.createTemp('brief-effects-');
      addTearDown(() => work.delete(recursive: true));
      final layers = [
        for (final effect in [EffectKind.spin, EffectKind.blackFlash])
          _zoom.copyWith(
            effect: effect,
            end: _start + const Duration(microseconds: 6000),
            intensity: 1,
          ),
        _zoom.copyWith(
          effect: EffectKind.negative,
          end: _start + const Duration(microseconds: 16667),
        ),
        _zoom.copyWith(
          effect: EffectKind.whiteFlash,
          start: _start + const Duration(microseconds: 1000),
          end: _start + const Duration(microseconds: 3000),
        ),
        _zoom.copyWith(
          effect: EffectKind.rgbSplit,
          start: _start + const Duration(microseconds: 4000),
          end: _start + const Duration(microseconds: 6000),
        ),
      ];
      final effects = EffectFrame.track(layers, 1)!;
      expect(
        await effects.prepare(
          work: work,
          start: _start,
          end: _end,
          frameRate: 60,
          checkCancelled: () {},
        ),
        isTrue,
      );
      final bytes = await File.fromUri(work.uri.resolve('effects.bin'))
          .readAsBytes();
      final data = ByteData.sublistView(bytes);
      expect(data.getUint32(4, Endian.little), 1);
      expect(data.getUint32(16, Endian.little), 0);
      double uniform(int i) => data.getFloat32(20 + 4 * i, Endian.little);
      expect(
        uniform(0),
        closeTo(-1, 1e-6),
        reason: 'A lone spin sample needs visible rotation',
      );
      expect(
        uniform(20),
        1,
        reason: 'The simultaneous flash starts at full intensity',
      );
      expect(uniform(16), 1);
      expect(uniform(19), closeTo(.25, 1e-6));
      expect(uniform(12), greaterThan(0));
    },
  );

  test(
    'zoom keeps its focus and light pulses follow source time independently',
    () {
      final layers = [_zoom, _zoom.copyWith(effect: EffectKind.whiteFlash)];
      final p = EffectFrame.sample(layers, _sample, 9 / 16)!;
      expect(p[0], lessThan(1));
      expect(p[0] * _zoom.x + p[1] * _zoom.y + p[4], closeTo(_zoom.x, 1e-6));
      expect(p[2] * _zoom.x + p[3] * _zoom.y + p[5], closeTo(_zoom.y, 1e-6));
      expect(p[19], closeTo(.75 * .75, 1e-6));
    },
  );

  test('sparse export merges overlaps, skips gaps and retains trim phase at 59.94 fps', () async {
    final work = await Directory.systemTemp.createTemp('effects-grid-');
    addTearDown(() => work.delete(recursive: true));
    const fps = 60000 / 1001;
    final grid = FrameGrid(_sample, _end, fps);
    final layers = [
      _zoom.copyWith(end: grid.time(4)),
      _zoom.copyWith(
        effect: EffectKind.negative,
        start: grid.time(2),
        end: grid.time(6),
      ),
      _zoom.copyWith(
        effect: EffectKind.rgbSplit,
        start: grid.time(21),
        end: grid.time(22),
      ),
    ];
    final track = EffectFrame.track(layers, 1)!;
    expect(
      await track.prepare(
        work: work,
        start: _sample,
        end: _end,
        frameRate: fps,
        checkCancelled: () {},
      ),
      isTrue,
    );
    final bytes = await File.fromUri(work.uri.resolve('effects.bin'))
        .readAsBytes();
    const stride = 4 + 4 * VideoEffects.uniformCount;
    expect(bytes.length, 16 + 7 * stride);
    final data = ByteData.sublistView(bytes);
    expect(String.fromCharCodes(bytes.take(4)), 'PFX1');
    expect(data.getUint32(4, Endian.little), 7);
    expect(data.getFloat64(8, Endian.little), fps);
    for (final (i, index) in [0, 1, 2, 3, 4, 5, 21].indexed) {
      final base = 16 + i * stride;
      expect(data.getUint32(base, Endian.little), index);
      final expected = EffectFrame.sample(layers, grid.time(index), 1)!;
      for (final (k, value) in expected.indexed) {
        expect(data.getFloat32(base + 4 + k * 4, Endian.little), value);
      }
    }
  });

  test(
    'a long effect can be cancelled during preparation and closes the track',
    () async {
      final work = await Directory.systemTemp.createTemp('effects-cancel-');
      addTearDown(() => work.delete(recursive: true));
      const end = Duration(minutes: 1);
      final track = EffectFrame.track([_zoom.copyWith(end: end)], 1)!;
      await expectLater(
        track.prepare(
          work: work,
          start: _start,
          end: end,
          frameRate: 60,
          checkCancelled: () => throw StateError('cancelled'),
        ),
        throwsStateError,
      );
      final file = File.fromUri(work.uri.resolve('effects.bin'));
      expect(await file.length(), lessThan(60 * 60 * 100));
      await file.delete();
    },
  );
}
