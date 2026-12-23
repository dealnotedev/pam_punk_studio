import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/linear_pcm.dart';
import 'package:pam_punk_studio/src/editor/time/live_audio.dart';
import 'package:pam_punk_studio/src/editor/time/live_pcm.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/media/audio_mix.dart';
import 'package:pam_punk_studio/src/media/time_filters.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_studio/src/platform/windows/windows_pcm_output.dart';

import 'source_frame.dart';

Duration _frames(int count) =>
    Duration(microseconds: (count * 1000000 / 48000).round());
const _start = Duration(seconds: 1);

/// The worker sees a simulated output queue driven by a real monotonic
/// clock. Tests exercise the isolate and PCM bytes without using speakers.
final class _Monitor implements PcmOutput {
  _Monitor(
    this.receiver, {
    this.fail = false,
    this.failOnce = false,
    this.reportReset = false,
    this.throwOnReset = false,
  });

  final SendPort receiver;
  final bool fail;
  final bool reportReset;
  bool failOnce;
  bool throwOnReset;
  final _clock = Stopwatch();
  int _submitted = 0;

  @override
  int get pendingFrames => math.max(0, _submitted - audioFrame(_clock.elapsed));

  @override
  bool pump(bool Function(Int16List) render) {
    if (failOnce) {
      failOnce = false;
      return false;
    }
    if (fail) return false;
    if (pendingFrames == 0) _drain();
    while (pendingFrames <= 2 * WindowsPcmOutput.frames) {
      final out = Int16List(2 * WindowsPcmOutput.frames);
      if (!render(out)) break;
      _submitted += WindowsPcmOutput.frames;
      _clock.start();
      receiver.send(out);
    }
    return true;
  }

  @override
  void reset() {
    if (throwOnReset) {
      throwOnReset = false;
      throw StateError('Output reset failed');
    }
    if (reportReset) receiver.send('reset');
    _drain();
  }

  void _drain() {
    _clock
      ..stop()
      ..reset();
    _submitted = 0;
  }

  @override
  void close() {}
}

Future<Int16List> _block(LinearPcm pcm, double frame, int count) async {
  final out = Int16List(count * 2);
  final timeout = Stopwatch()..start();
  while (!pcm.read(frame, out)) {
    expect(timeout.elapsed, lessThan(const Duration(seconds: 5)));
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(pcm.failed, isFalse);
  return out;
}

LiveAudioMixer _mixer(TimeEdit edit, {int length = 16, AudioMix? mix}) {
  final end = _start + _frames(length);
  final map = TimeMap(
    start: _start,
    end: end,
    layers: [
      Caption(id: 1, text: 'Live', start: _start, end: end, timing: edit),
    ],
    sourceFrame: testSourceFrame,
  );
  return LiveAudioMixer(map, mix ?? AudioMix(const []));
}

Int16List _render(
  LiveAudioMixer mixer,
  int count, {
  double frame = 0,
  double rate = 1,
  double volume = 1,
  int? Function(int, int)? read,
}) {
  final out = Int16List(count * 2);
  final ready = mixer.render(
    out,
    frame: frame,
    rate: rate,
    volume: volume,
    read: read ?? (i, ch) => (i - 48000 + 1) * (ch == 0 ? 100 : -100),
  );
  expect(ready, isTrue);
  return out;
}

void main() {
  test('source mute ignores linear and cached samples but keeps the cue', () {
    final mix = AudioMix([
      SoundCue(
        samples: Int16List.fromList([200, -300, 400, -500]),
        start: _frames(1),
        end: _frames(3),
      ),
    ], sourceMuted: true);
    final map = TimeMap(
      layers: const [],
      start: _start,
      end: _start * 2,
      sourceFrame: testSourceFrame,
    );
    for (final mixer in [
      LiveAudioMixer(map, mix),
      _mixer(TimeEdit.defaults(TimeKind.reverse), mix: mix),
    ]) {
      expect(mixer.lookAhead(0, 100), isEmpty);
      final out = Int16List(8);
      void render(int frame) {
        mixer.render(
          out,
          frame: frame.toDouble(),
          rate: 1,
          volume: .5,
          read: (_, _) => fail('Read a muted source'),
          linear: mixer.linearStart == null
              ? null
              : (Int16List(8)..fillRange(0, 8, 6000)),
        );
      }

      render(0);
      expect(out, [0, 0, 100, -150, 200, -250, 0, 0]);
      render(4);
      expect(out, everyElement(0));
    }
  });

  test('monitor mixes a pitch-corrected stream, ducking and cue on the output clock', () {
    final map = TimeMap(
      layers: const [],
      start: _start,
      end: _start * 2,
      sourceFrame: testSourceFrame,
    );
    final mixer = LiveAudioMixer(
      map,
      AudioMix([
        SoundCue(
          samples: Int16List(96000)..fillRange(0, 96000, 1000),
          start: Duration.zero,
          end: _start,
          duck: .5,
        ),
      ]),
    );
    expect(mixer.linearStart, 48000);
    final out = Int16List(6);
    final ready = mixer.render(
      out,
      frame: 12000,
      rate: .25,
      volume: .5,
      read: (_, _) => fail('Already decoded by the continuous stream'),
      linear: Int16List.fromList([1000, -1000, 2000, -2000, 3000, -3000]),
    );
    expect(ready, isTrue);
    expect(out, [750, 250, 1000, 0, 1250, -250]);
  });

  test(
    'live cue edits reach the running queue without waiting for a clock tick',
    () async {
      final port = ReceivePort();
      addTearDown(port.close);
      final events = StreamIterator<dynamic>(port);
      addTearDown(events.cancel);
      final uploads = <int>[];
      final audio = LiveAudio.withOutput(
        _Monitor(port.sendPort, reportReset: true),
        onUnavailable: () => fail('Unexpected audio error'),
        onSampleTransfer: uploads.add,
      );
      addTearDown(audio.dispose);
      const video = VideoInfo(
        path: 'silent.mp4',
        duration: Duration(seconds: 3),
        hasAudio: false,
      );
      audio.prepare(video: video, ffmpeg: 'unused');
      final samples = Int16List(288000)..fillRange(0, 288000, 8000);
      void configure(double gain) => audio.configure(
        map: TimeMap(
          layers: const [],
          start: Duration.zero,
          end: video.duration,
          sourceFrame: testSourceFrame,
        ),
        mix: AudioMix([
          SoundCue(
            samples: samples,
            start: Duration.zero,
            end: video.duration,
            gain: gain,
          ),
        ]),
      );
      Future<void> hear(int expected) async {
        while (await events.moveNext().timeout(const Duration(seconds: 4))) {
          expect(
            events.current,
            isA<Int16List>(),
            reason: 'The output queue must stay open',
          );
          final block = events.current as Int16List;
          if (block.first == expected) {
            expect(block, everyElement(expected));
            return;
          }
        }
        fail('Output closed before receiving $expected');
      }

      configure(1);
      audio.sync(position: Duration.zero, playing: true, rate: 1, volume: 100);
      await hear(8000);
      configure(.5);
      await hear(4000);
      configure(1);
      await hear(8000);
      expect(uploads, [samples.lengthInBytes]);
    },
  );

  test('a worker failure while paused is reported and replay starts a fresh worker', () async {
    final port = ReceivePort();
    addTearDown(port.close);
    final events = StreamIterator<dynamic>(port);
    addTearDown(events.cancel);
    final failure = Completer<void>();
    final audio = LiveAudio.withOutput(
      _Monitor(port.sendPort, throwOnReset: true),
      onUnavailable: failure.complete,
    );
    addTearDown(audio.dispose);
    const video = VideoInfo(
      path: 'silent.mp4',
      duration: Duration(seconds: 4),
      hasAudio: false,
    );
    final samples = Int16List(384000)
      ..fillRange(0, 96000, 400)
      ..fillRange(96000, 384000, 800);
    audio.prepare(video: video, ffmpeg: 'unused');
    audio.configure(
      map: TimeMap(
        layers: const [],
        start: Duration.zero,
        end: video.duration,
        sourceFrame: testSourceFrame,
      ),
      mix: AudioMix([
        SoundCue(samples: samples, start: Duration.zero, end: video.duration),
      ]),
    );
    audio.sync(position: Duration.zero, playing: true, rate: 1, volume: 100);
    expect(await events.moveNext().timeout(const Duration(seconds: 3)), isTrue);
    expect(events.current as Int16List, everyElement(400));
    audio.reset();
    await failure.future.timeout(const Duration(seconds: 2));
    expect(audio.failure, AudioFailure.worker);
    audio.sync(position: _start * 2, playing: true, rate: 1, volume: 100);
    do {
      expect(
        await events.moveNext().timeout(const Duration(seconds: 3)),
        isTrue,
      );
    } while ((events.current as Int16List).first == 400);
    expect(events.current as Int16List, everyElement(800));
  });

  test('the audio worker plays consecutive buffers without UI updates and stops on reset', () async {
    final port = ReceivePort();
    addTearDown(port.close);
    final blocks = <Int16List>[];
    final ready = Completer<void>();
    port.listen((block) {
      blocks.add(block as Int16List);
      if (blocks.length == 10) ready.complete();
    });
    final audio = LiveAudio.withOutput(
      _Monitor(port.sendPort),
      onUnavailable: () => fail('Unexpected audio error'),
    );
    addTearDown(audio.dispose);
    const video = VideoInfo(
      path: 'silent.mp4',
      duration: Duration(seconds: 2),
      hasAudio: false,
    );
    audio.prepare(video: video, ffmpeg: 'unused');
    audio.configure(
      map: TimeMap(
        layers: const [],
        start: Duration.zero,
        end: video.duration,
        sourceFrame: testSourceFrame,
      ),
      mix: AudioMix([
        SoundCue(
          samples: Int16List(192000)..fillRange(0, 192000, 8000),
          start: Duration.zero,
          end: video.duration,
        ),
      ]),
    );
    audio.prime(position: Duration.zero, rate: 1, volume: 50);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(blocks, isEmpty);
    audio.sync(position: Duration.zero, playing: true, rate: 1, volume: 50);
    await ready.future.timeout(const Duration(seconds: 4));
    audio.reset();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final count = blocks.length;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(blocks.length, count);
    expect(blocks.expand((b) => b), everyElement(1000));
  });

  test(
    'reconnecting the output resumes at the current cue, skipping missed audio',
    () async {
      final port = ReceivePort();
      addTearDown(port.close);
      final failure = Completer<void>();
      final audio = LiveAudio.withOutput(
        _Monitor(port.sendPort, failOnce: true),
        onUnavailable: failure.complete,
      );
      addTearDown(audio.dispose);
      const video = VideoInfo(
        path: 'silent.mp4',
        duration: Duration(seconds: 4),
        hasAudio: false,
      );
      audio.prepare(video: video, ffmpeg: 'unused');
      audio.configure(
        map: TimeMap(
          layers: const [],
          start: Duration.zero,
          end: video.duration,
          sourceFrame: testSourceFrame,
        ),
        mix: AudioMix([
          SoundCue(
            samples: Int16List(384000)
              ..fillRange(0, 96000, 1000)
              ..fillRange(96000, 384000, 3000),
            start: Duration.zero,
            end: video.duration,
          ),
        ]),
      );
      final clock = Stopwatch()..start();
      void sync() => audio.sync(
        position: clock.elapsed,
        playing: true,
        rate: 1,
        volume: 100,
      );
      sync();
      await failure.future.timeout(const Duration(seconds: 4));
      expect(audio.failure, AudioFailure.output);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      sync();
      final block = await port.first.timeout(const Duration(seconds: 2));
      expect(block as Int16List, everyElement(3000));
    },
  );

  test('muted and paused playback never launch a missing decoder or open the output', () async {
    final port = ReceivePort();
    addTearDown(port.close);
    final audio = LiveAudio.withOutput(
      _Monitor(port.sendPort, fail: true),
      onUnavailable: () => fail('Unexpected audio error'),
    );
    const video = VideoInfo(
      path: 'missing.mp4',
      duration: _start,
      hasAudio: true,
    );
    audio.prepare(video: video, ffmpeg: 'missing');
    audio.configure(
      map: TimeMap(
        layers: const [],
        start: Duration.zero,
        end: video.duration,
        sourceFrame: testSourceFrame,
      ),
      mix: AudioMix(const []),
    );
    audio.prime(position: Duration.zero, rate: 2, volume: 0);
    audio.sync(position: Duration.zero, playing: true, rate: 2, volume: 0);
    audio.sync(position: Duration.zero, playing: false, rate: 2, volume: 100);
    audio.configure(
      map: TimeMap(
        layers: const [],
        start: Duration.zero,
        end: video.duration,
        sourceFrame: testSourceFrame,
      ),
      mix: AudioMix(const [], sourceMuted: true),
    );
    expect(audio.sourceMuted, isTrue);
    audio.prime(position: Duration.zero, rate: 1, volume: 100);
    audio.sync(position: Duration.zero, playing: true, rate: 1, volume: 100);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await audio.dispose();
  });

  group('Live recording clock', () {
    final forward = List<double>.generate(16, (i) => i.toDouble());
    final backward = forward.reversed.toList();
    for (final (edit, positions) in <(TimeEdit, List<double>)>[
      (
        TimeEdit.defaults(TimeKind.slowMotion),
        [for (var i = 0; i < 32; i++) (i / 2).clamp(0, 15)],
      ),
      (
        TimeEdit.defaults(TimeKind.speedUp),
        [for (var i = 0; i < 16; i += 2) i.toDouble()],
      ),
      (
        const TimeEdit(kind: TimeKind.speedRamp, speed: .5, endSpeed: 1.5),
        [for (var i = 0; i < 16; i++) .5 * i + i * i / 32],
      ),
      (TimeEdit.defaults(TimeKind.reverse), backward),
      (TimeEdit.defaults(TimeKind.replay), [...forward, ...forward]),
      (
        TimeEdit.defaults(TimeKind.boomerang),
        [...forward, ...backward, ...forward],
      ),
      (
        TimeEdit.defaults(TimeKind.stutter),
        [for (var i = 0; i < 4; i++) ...forward],
      ),
    ]) {
      test('${edit.kind.label} maps both channels on a nonzero trim', () {
        final mixer = _mixer(edit);
        final out = _render(mixer, positions.length + 4);
        expect(mixer.length, positions.length);
        for (final (i, pos) in positions.indexed) {
          final value = ((pos + 1) * 100).round();
          expect(out[2 * i], closeTo(value, 1), reason: 'frame $i');
          expect(out[2 * i + 1], closeTo(-value, 1));
        }
        expect(out.skip(positions.length * 2), everyElement(0));
      });
    }

    test('pause resumes with the first unplayed stereo sample', () {
      final mixer = _mixer(TimeEdit.defaults(TimeKind.pause));
      expect(mixer.length, 48016);
      expect(mixer.lookAhead(0, 48000), isEmpty);
      final transition = _render(mixer, 5, frame: 47998);
      expect(transition, [0, 0, 0, 0, 100, -100, 200, -200, 300, -300]);
      expect(_render(mixer, 1, frame: 48015), [1600, -1600]);
    });

    test('a freeze and a muted pass silence only the recording', () {
      final mix = AudioMix([
        SoundCue(
          samples: Int16List.fromList([200, -300, 400, -500]),
          start: _frames(1),
          end: _frames(3),
        ),
      ]);
      for (final edit in [
        TimeEdit.defaults(TimeKind.freezeFrame),
        const TimeEdit(kind: TimeKind.reverse, muteAudio: true),
      ]) {
        final mixer = _mixer(edit, mix: mix);
        final out = _render(
          mixer,
          4,
          read: (_, _) => fail('Read a muted frame'),
        );
        expect(out, [0, 0, 200, -300, 400, -500, 0, 0]);
        expect(mixer.lookAhead(0, 12000), isEmpty);
      }
    });

    test('monitor rate, gain and ducking apply on the edited clock', () {
      final cue = Int16List(48000 * 2);
      for (var i = 0; i < 48000; i++) {
        cue[2 * i] = i ~/ 2;
        cue[2 * i + 1] = -i ~/ 2;
      }
      final mix = AudioMix([
        SoundCue(
          samples: cue,
          start: Duration.zero,
          end: _frames(48000),
          duck: .5,
        ),
      ]);
      final mixer = _mixer(
        TimeEdit.defaults(TimeKind.slowMotion),
        length: 48000,
        mix: mix,
      );
      final out = _render(
        mixer,
        3,
        rate: 2,
        frame: 12000,
        volume: .5,
        read: (i, _) => 2000 + 4 * (i - 54000),
      );
      expect(out, [3500, -2500, 3502, -2500, 3503, -2499]);
    });

    test('a block can straddle a reverse boundary and a normal gap', () {
      final map = TimeMap(
        start: _start,
        end: _start + _frames(12),
        layers: [
          Caption(
            id: 1,
            text: 'Back',
            timing: TimeEdit.defaults(TimeKind.reverse),
            start: _start + _frames(3),
            end: _start + _frames(8),
          ),
        ],
        sourceFrame: testSourceFrame,
      );
      final mixer = LiveAudioMixer(map, AudioMix(const []));
      final out = _render(mixer, 9, frame: 1);
      expect(
        [for (var i = 0; i < out.length; i += 2) out[i]],
        [200, 300, 800, 700, 600, 500, 400, 900, 1000],
      );
      expect(mixer.lookAhead(1, 10), [
        48001,
        48002,
        48007,
        48003,
        48008,
        48010,
      ]);
    });

    test(
      'a speed edit uses the filtered samples only inside its boundaries',
      () {
        final map = TimeMap(
          start: _start,
          end: _start + _frames(12),
          layers: [
            Caption(
              id: 1,
              text: 'Fast',
              timing: TimeEdit.defaults(TimeKind.speedUp),
              start: _start + _frames(2),
              end: _start + _frames(8),
            ),
          ],
          sourceFrame: testSourceFrame,
        );
        final mixer = LiveAudioMixer(map, AudioMix(const []));
        final out = Int16List(14);
        final ready = mixer.render(
          out,
          frame: 0,
          rate: 1,
          volume: 1,
          read: (i, _) => i - 48000,
          speedSamples: Int16List.fromList([
            for (var i = 0; i < 7; i++) ...[100 + i, -100 - i],
          ]),
        );
        expect(ready, isTrue);
        expect(out, [0, 0, 1, 1, 102, -102, 103, -103, 104, -104, 8, 8, 9, 9]);
        expect(mixer.lookAhead(0, 7, rate: 2), isEmpty);
      },
    );

    test('cold data never queues a stale silent block', () {
      final out = Int16List(32);
      final mixer = _mixer(TimeEdit.defaults(TimeKind.reverse));
      expect(
        mixer.render(out, frame: 0, rate: 1, volume: 1, read: (_, _) => null),
        isFalse,
      );
      expect(out, everyElement(0));
      expect(_render(mixer, 1, frame: 8), [800, -800]);
    });

    test(
      'a silent gap before a distant cue opens no audio device or decoder',
      () async {
        final audio = LiveAudio(
          onUnavailable: () => fail('Unexpected audio error'),
        );
        const video = VideoInfo(
          path: 'silent.mp4',
          duration: Duration(seconds: 3),
          hasAudio: false,
        );
        audio.prepare(video: video, ffmpeg: 'unused');
        audio.configure(
          map: TimeMap(
            layers: const [],
            start: _start,
            end: video.duration,
            sourceFrame: testSourceFrame,
          ),
          mix: AudioMix([
            SoundCue(
              samples: Int16List.fromList([100, -100]),
              start: _start,
              end: _start + _frames(1),
            ),
          ]),
        );
        audio.sync(
          position: Duration.zero,
          playing: true,
          rate: 1,
          volume: 100,
        );
        await audio.dispose();
      },
    );
  });

  if (!const bool.fromEnvironment('PAM_TEST_TIME_EXPORT')) return;

  final ffmpeg = File(
    const String.fromEnvironment(
      'SOUND_TEST_FFMPEG',
      defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
    ),
  ).absolute.path;

  test(
    'speed edits match the export graph on both channels after a trim',
    () async {
      final work = await Directory.systemTemp.createTemp('pam pitch ');
      addTearDown(() => work.delete(recursive: true));
      final source = File('${work.path}/tone.wav');
      await _writeWav(
        source,
        seconds: 5,
        sample: (i) =>
            (12000 * math.sin(i * 440 * 2 * math.pi / 48000)).round(),
      );
      final map = TimeMap(
        layers: [
          for (final (i, edit) in [
            TimeEdit.defaults(TimeKind.speedUp),
            TimeEdit.defaults(TimeKind.slowMotion),
            const TimeEdit(
              kind: TimeKind.speedUp,
              speed: 2,
              preservePitch: false,
            ),
            const TimeEdit(
              kind: TimeKind.slowMotion,
              speed: .5,
              preservePitch: false,
            ),
          ].indexed)
            Caption(
              id: i + 1,
              text: edit.kind.label,
              start: _start + _frames(4800 + i * 19200),
              end: _start + _frames(4800 + (i + 1) * 19200),
              timing: edit,
            ),
        ],
        start: _start,
        end: _start * 3,
        sourceFrame: testSourceFrame,
      );
      final result = await Process.run(ffmpeg, [
        '-v',
        'error',
        '-noaccurate_seek',
        '-ss',
        '1',
        '-i',
        source.path,
        '-filter_complex',
        TimeFilters(map.plan!).audio,
        '-ar',
        '48000',
        '-ac',
        '2',
        '-f',
        's16le',
        '-',
      ], stdoutEncoding: null);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final exported = Int16List.sublistView(result.stdout as Uint8List);
      for (final pass in map.plan!.passes.where((p) => !p.uninterrupted)) {
        final begin = audioFrame(pass.start);
        final end = audioFrame(pass.end);
        final pcm = LinearPcm.speedEdit(
          ffmpeg: ffmpeg,
          path: source.path,
          pass: pass,
          sourceStart: audioFrame(map.start + pass.from),
          videoDelay: Duration.zero,
          position: begin,
          rate: 1,
        );
        try {
          final out = await _block(pcm, begin.toDouble(), end - begin);
          final expected = Int16List.sublistView(exported, begin * 2, end * 2);
          var maxError = 0;
          for (var i = 0; i < out.length; i++) {
            maxError = math.max(maxError, (out[i] - expected[i]).abs());
          }
          expect(
            maxError,
            lessThanOrEqualTo(1),
            reason: '${pass.initial}x, preservePitch=${pass.preservePitch}',
          );
        } finally {
          await pcm.close();
        }
      }
    },
  );

  test(
    'preview switches pitch at the playhead and keeps it after seeking',
    () async {
      final work = await Directory.systemTemp.createTemp('pam pitch seek ');
      addTearDown(() => work.delete(recursive: true));
      final source = File('${work.path}/tone.wav');
      await _writeWav(
        source,
        seconds: 8,
        sample: (i) =>
            (12000 * math.sin(i * 440 * 2 * math.pi / 48000)).round(),
      );
      final port = ReceivePort();
      addTearDown(port.close);
      final events = StreamIterator<dynamic>(port);
      addTearDown(events.cancel);
      final audio = LiveAudio.withOutput(
        _Monitor(port.sendPort, reportReset: true),
        onUnavailable: () => fail('Unexpected audio failure'),
      );
      addTearDown(audio.dispose);
      audio.prepare(
        video: VideoInfo(
          path: source.path,
          duration: _start * 8,
          hasAudio: true,
        ),
        ffmpeg: ffmpeg,
      );
      var first = true;
      for (final (speed, preserve, hz) in [
        (2.0, true, 440),
        (2.0, false, 880),
        (.5, false, 220),
        (.5, true, 440),
      ]) {
        final edit = TimeEdit(
          kind: speed < 1 ? TimeKind.slowMotion : TimeKind.speedUp,
          speed: speed,
          preservePitch: preserve,
        );
        final map = TimeMap(
          layers: [
            Caption(
              id: 1,
              text: 'Voice',
              start: _start,
              end: _start * 7,
              timing: edit,
            ),
          ],
          start: _start,
          end: _start * 7,
          sourceFrame: testSourceFrame,
        );
        audio.configure(map: map, mix: AudioMix(const []));
        audio.sync(position: _start * 2, playing: true, rate: 1, volume: 100);
        // The previous queue must be flushed even if only the switch changed.
        if (!first) {
          while (await events.moveNext().timeout(const Duration(seconds: 3))) {
            if (events.current == 'reset') break;
          }
        }
        first = false;
        var cycles = 0;
        var previous = 0;
        for (var i = 0; i < 10; i++) {
          expect(
            await events.moveNext().timeout(const Duration(seconds: 3)),
            isTrue,
          );
          final samples = events.current as Int16List;
          for (var j = 0; j < samples.length; j += 2) {
            if (previous < 0 && samples[j] >= 0) cycles++;
            previous = samples[j];
          }
        }
        expect(
          cycles * 5,
          closeTo(hz, 10),
          reason: '$speed×, preservePitch=$preserve',
        );
      }
    },
  );

  for (final reverse in [false, true]) {
    test(
      'cue edits preserve ${reverse ? 'paged' : 'linear'} audio until the source is muted',
      () async {
        final work = await Directory.systemTemp.createTemp('pam live edits ');
        addTearDown(() => work.delete(recursive: true));
        final source = File('${work.path}/cue.wav');
        await _writeWav(source, seconds: 6, sample: (i) => 1000 + i % 8000);
        final video = VideoInfo(
          path: source.path,
          duration: const Duration(seconds: 6),
          hasAudio: true,
        );
        final port = ReceivePort();
        addTearDown(port.close);
        final events = StreamIterator<dynamic>(port);
        addTearDown(events.cancel);
        final uploads = <int>[];
        final audio = LiveAudio.withOutput(
          _Monitor(port.sendPort, reportReset: true),
          onUnavailable: () => fail('Unexpected audio error'),
          onSampleTransfer: uploads.add,
        );
        addTearDown(audio.dispose);
        audio.prepare(video: video, ffmpeg: ffmpeg);
        TimeMap clock() => TimeMap(
          start: _start,
          end: video.duration,
          layers: [
            if (reverse)
              Caption(
                id: 1,
                text: 'Back',
                start: _start,
                end: video.duration,
                timing: const TimeEdit(kind: TimeKind.reverse),
              ),
          ],
          sourceFrame: testSourceFrame,
        );
        final cue = Int16List(480000)..fillRange(0, 480000, 1000);
        void edit(double gain, {bool sourceMuted = false}) => audio.configure(
          map: clock(),
          mix: AudioMix([
            SoundCue(
              samples: cue,
              start: Duration.zero,
              end: video.duration,
              gain: gain,
            ),
          ], sourceMuted: sourceMuted),
        );
        Future<Int16List> next() async {
          expect(
            await events.moveNext().timeout(const Duration(seconds: 4)),
            isTrue,
          );
          expect(
            events.current,
            isA<Int16List>(),
            reason: 'Unexpected device reset',
          );
          return events.current as Int16List;
        }

        audio.configure(map: clock(), mix: AudioMix(const []));
        audio.sync(
          position: Duration.zero,
          playing: true,
          rate: 1,
          volume: 100,
        );
        // Stereo source is anti-phase, cue is in phase. Read both independently.
        final initial = await next();
        int sourceAt(Int16List block) => (block[0] - block[1]) ~/ 2;
        var sourceFrame = sourceAt(initial);
        final heard = <int>{};
        for (var i = 1; i <= 18; i++) {
          // 60 live parameter updates, then undo the change.
          if (i <= 10) {
            for (var step = 1; step <= 6; step++) {
              edit(((i - 1) * 6 + step) / 60);
            }
          } else if (i == 15) {
            edit(0);
          }
          final block = await next();
          sourceFrame =
              1000 + (sourceFrame - 1000 + (reverse ? -960 : 960)) % 8000;
          expect(
            sourceAt(block),
            sourceFrame,
            reason: 'Source gap in block $i',
          );
          heard.add((block[0] + block[1]) ~/ 2);
        }
        expect(heard, contains(1000));
        expect(heard.length, greaterThan(3));
        final last = await next();
        expect(last[0] + last[1], 0);
        expect(uploads, [cue.lengthInBytes]);

        // Switching source mute must discard all queued or cached audio.
        Future<void> toggleMute(bool muted) async {
          edit(1, sourceMuted: muted);
          while (await events.moveNext().timeout(const Duration(seconds: 4))) {
            if (events.current == 'reset') break;
          }
          audio.sync(position: _start, playing: true, rate: 1, volume: 100);
        }

        await toggleMute(true);
        for (var i = 0; i < 6; i++) {
          expect(await next(), everyElement(1000));
        }
        await toggleMute(false);
        // The cue can play while the source decoder restarts.
        var restored = await next();
        while (sourceAt(restored) == 0) {
          restored = await next();
        }
        expect(sourceAt(restored), inInclusiveRange(1000, 8999));
        expect(restored[0] + restored[1], 2000);
      },
    );
  }

  test(
    'retrying a missing recording track decodes it at the current playhead',
    () async {
      final work = await Directory.systemTemp.createTemp('pam audio retry ');
      addTearDown(() => work.delete(recursive: true));
      final source = File('${work.path}/repaired.wav');
      final video = VideoInfo(
        path: source.path,
        duration: const Duration(seconds: 5),
        hasAudio: true,
      );
      final port = ReceivePort();
      addTearDown(port.close);
      final restored = Completer<void>();
      port.listen((block) {
        if ((block as Int16List).first == 3000 && !restored.isCompleted) {
          restored.complete();
        }
      });
      final failure = Completer<void>();
      final audio = LiveAudio.withOutput(
        _Monitor(port.sendPort),
        onUnavailable: failure.complete,
      );
      addTearDown(audio.dispose);
      audio.prepare(video: video, ffmpeg: ffmpeg);
      audio.configure(
        map: TimeMap(
          layers: const [],
          start: Duration.zero,
          end: video.duration,
          sourceFrame: testSourceFrame,
        ),
        mix: AudioMix(const []),
      );
      audio.sync(position: Duration.zero, playing: true, rate: 1, volume: 100);
      await failure.future.timeout(const Duration(seconds: 3));
      expect(audio.failure, AudioFailure.decode);
      await _writeWav(
        source,
        seconds: 5,
        sample: (i) => i < 48000 ? 1000 : 3000,
      );
      audio.retry();
      expect(audio.failure, isNull);
      audio.sync(position: _start * 2, playing: true, rate: 1, volume: 100);
      await restored.future.timeout(const Duration(seconds: 2));
    },
  );

  test('continuous PCM preserves tone frequency across the five monitor speeds after a trim', () async {
    final work = await Directory.systemTemp.createTemp('pam tempo ');
    addTearDown(() => work.delete(recursive: true));
    final source = File('${work.path}/tone.wav');
    await _writeWav(
      source,
      seconds: 6,
      sample: (i) {
        final hz = i < 48000 ? 220 : 440;
        return (12000 * math.sin(i * hz * 2 * math.pi / 48000)).round();
      },
    );
    for (final rate in [.25, .5, 1.0, 1.5, 2.0]) {
      const first = 49000;
      final pcm = LinearPcm(
        ffmpeg: ffmpeg,
        path: source.path,
        first: first,
        rate: rate,
      );
      try {
        final out = await _block(pcm, first + rate * 9600, 24000);
        var crossings = 0;
        for (var i = 2; i < out.length; i += 2) {
          if (out[i] >= 0 && out[i - 2] < 0) crossings++;
        }
        expect(crossings * 2, closeTo(440, 4), reason: 'at ${rate}x');
      } finally {
        await pcm.close();
      }
    }
    await source.delete();
  });

  test('worker restarts at the new source position after rapid seeks and releases a live pipe', () async {
    final work = await Directory.systemTemp.createTemp('pam stream ');
    addTearDown(() => work.delete(recursive: true));
    final source = File('${work.path}/trim.wav');
    await _writeWav(
      source,
      seconds: 12,
      sample: (i) {
        if (i < 48000) return 1000;
        if (i < 144000) return 2000;
        return 3000;
      },
    );
    final video = VideoInfo(
      path: source.path,
      duration: const Duration(seconds: 12),
      hasAudio: true,
    );
    final port = ReceivePort();
    addTearDown(port.close);
    final first = Completer<void>(), last = Completer<void>();
    port.listen((block) {
      final sample = (block as Int16List)[0];
      if (sample == 2000 && !first.isCompleted) first.complete();
      if (sample == 3000 && !last.isCompleted) last.complete();
    });
    final audio = LiveAudio.withOutput(
      _Monitor(port.sendPort),
      onUnavailable: () => fail('Unexpected audio error'),
    );
    addTearDown(audio.dispose);
    audio.prepare(video: video, ffmpeg: ffmpeg);
    audio.configure(
      map: TimeMap(
        layers: const [],
        start: _start,
        end: video.duration,
        sourceFrame: testSourceFrame,
      ),
      mix: AudioMix(const []),
    );
    audio.prime(position: Duration.zero, rate: 1, volume: 100);
    audio.sync(position: Duration.zero, playing: true, rate: 1, volume: 100);
    await first.future.timeout(const Duration(seconds: 4));
    for (var i = 1; i <= 16; i++) {
      audio.reset();
      audio.prime(
        position: Duration(milliseconds: i * 60),
        rate: .5,
        volume: 100,
      );
    }
    audio.reset();
    audio.sync(
      position: const Duration(seconds: 3),
      playing: true,
      rate: 1,
      volume: 100,
    );
    await last.future.timeout(const Duration(seconds: 4));
    await audio.clear();
    await source.delete();
  });

  test(
    'bundled PCM reader seeks, evicts old pages and discards cancelled jobs',
    () async {
      final work = await Directory.systemTemp.createTemp('pam live audio ');
      addTearDown(() => work.delete(recursive: true));
      final source = File('${work.path}/bed.wav');
      await _writeWav(source);
      final video = VideoInfo(
        path: source.path,
        duration: const Duration(seconds: 57),
        hasAudio: true,
      );
      const first = 48000 + 951;
      final stream = LinearPcm(
        ffmpeg: ffmpeg,
        path: source.path,
        first: first,
        rate: 1,
      );
      try {
        // Read through two wraps of the bounded pipe buffer and a rewind.
        for (final offset in [0, 95993, 192400, 192000]) {
          final block = await _block(stream, (first + offset).toDouble(), 960);
          expect(block[0], _sample(first + offset));
          expect(block.last, -_sample(first + offset + 959));
        }
      } finally {
        await stream.close();
      }
      final pcm = LivePcm();
      addTearDown(pcm.clear);
      void warm(int second) => pcm.prepare(
        video: video,
        ffmpeg: ffmpeg,
        sourcePosition: Duration(seconds: second),
      );
      warm(0);
      warm(23);
      warm(41);
      await pcm.settled;
      expect(pcm.failed, isFalse);
      expect(pcm.read(0, 0), isNull);
      expect(pcm.read(41 * 48000, 0), _sample(41 * 48000));
      pcm.request([8 * 48000 - 1, 8 * 48000]);
      await pcm.settled;
      for (final i in [8 * 48000 - 1, 8 * 48000, 8 * 48000 + 1]) {
        expect(pcm.read(i, 0), _sample(i));
        expect(pcm.read(i, 1), -_sample(i));
      }
      final reverse = _mixer(TimeEdit.defaults(TimeKind.reverse));
      final decoded = _render(reverse, 16, read: pcm.read);
      expect(decoded[0], _sample(48015));
      expect(decoded.last, -_sample(48000));
      for (var second = 16; second <= 56; second += 8) {
        warm(second);
        await pcm.settled;
        expect(
          pcm.read(second * 48000 + 123, 0),
          _sample(second * 48000 + 123),
        );
      }
      expect(pcm.read(0, 0), isNull);
      warm(0);
      await pcm.clear();
      expect(pcm.hasAudio, isFalse);
      expect(await work.list().length, 1);
    },
  );
}

int _sample(int frame) => frame % 30001 - 15000;

Future<void> _writeWav(
  File file, {
  int seconds = 57,
  int Function(int) sample = _sample,
}) async {
  final count = seconds * 48000;
  final wav = ByteData(44 + count * 4);
  void label(int offset, String text) =>
      wav.buffer.asUint8List().setAll(offset, text.codeUnits);
  void u32(int offset, int value) =>
      wav.setUint32(offset, value, Endian.little);
  void u16(int offset, int value) =>
      wav.setUint16(offset, value, Endian.little);
  label(0, 'RIFF');
  u32(4, wav.lengthInBytes - 8);
  label(8, 'WAVE');
  label(12, 'fmt ');
  u32(16, 16);
  u16(20, 1);
  u16(22, 2);
  u32(24, 48000);
  u32(28, 192000);
  u16(32, 4);
  u16(34, 16);
  label(36, 'data');
  u32(40, count * 4);
  final pcm = wav.buffer.asInt16List(44);
  for (var i = 0; i < count; i++) {
    pcm[2 * i] = sample(i);
    pcm[2 * i + 1] = -sample(i);
  }
  await file.writeAsBytes(wav.buffer.asUint8List());
}
