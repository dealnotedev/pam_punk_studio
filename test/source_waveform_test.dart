import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/timeline_waveform.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/source_waveform.dart';
import 'package:pam_punk_studio/src/media/speed_curve.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

Duration _ms(int value) => Duration(milliseconds: value);

void main() {
  test('peak queries include only intersecting bins inside the recording', () {
    final waveform = SourceWaveform(
      duration: _ms(100),
      peaks: [0.25, 1, 0, 0.5, 0.125],
    );
    expect(waveform.peakBetween(_ms(-10), _ms(20)), 0.25);
    expect(waveform.peakBetween(_ms(19), _ms(21)), 1);
    expect(waveform.peakBetween(_ms(40), _ms(60)), 0);
    expect(waveform.peakBetween(_ms(80), _ms(105)), 0.125);
    expect(waveform.peakBetween(_ms(-10), _ms(0)), 0);
    expect(waveform.peakBetween(_ms(100), _ms(150)), 0);
    expect(waveform.peakBetween(_ms(21), _ms(21)), 0);
    expect(waveform.peakBetween(_ms(40), _ms(20)), 0);
  });

  test('peaks at every zoom level match a scan of the original bins', () {
    final random = math.Random(113);
    final peaks = List.generate(10007, (_) => random.nextInt(32769) / 32768);
    final waveform = SourceWaveform(duration: _ms(peaks.length), peaks: peaks);
    for (var length = 1; length < peaks.length; length *= 2) {
      for (var i = 0; i < 12; i++) {
        final start = random.nextInt(peaks.length - length);
        final end = start + length;
        expect(
          waveform.peakBetween(_ms(start), _ms(end)),
          peaks.getRange(start, end).reduce(math.max),
        );
      }
    }
  });

  test('absent audio or an unavailable decoder returns no waveform', () async {
    for (final hasAudio in [false, true]) {
      final task = SourceWaveformTask(
        ffmpegPath: 'missing-waveform-decoder',
        video: VideoInfo(
          path: 'clip.mp4',
          duration: _ms(50),
          hasAudio: hasAudio,
        ),
      );
      expect(await task.result, isNull);
    }
  });

  final ffmpeg = File(
    const String.fromEnvironment(
      'SOUND_TEST_FFMPEG',
      defaultValue: 'build/windows/x64/ffmpeg-runtime/runtime/bin/ffmpeg.exe',
    ),
  ).absolute;
  if (!ffmpeg.existsSync()) return;

  late Directory work;
  late File source;
  setUp(() async {
    work = await Directory.systemTemp.createTemp('source waveform ');
    addTearDown(() => work.delete(recursive: true));
    source = File('${work.path}/source.wav');
    await _writeImpulses(source);
  });

  SourceWaveformTask scan(File file, Duration duration) => SourceWaveformTask(
    ffmpegPath: ffmpeg.path,
    video: VideoInfo(path: file.path, duration: duration, hasAudio: true),
  );

  test(
    'both channels retain single-sample peaks and the tail stays silent',
    () async {
      final waveform = (await scan(source, _ms(2000)).result)!;
      expect(waveform.duration, _ms(2000));
      expect(waveform.peakBetween(_ms(0), _ms(100)), 0);
      expect(waveform.peakBetween(_ms(100), _ms(105)), 0.5);
      expect(waveform.peakBetween(_ms(105), _ms(900)), 0);
      expect(waveform.peakBetween(_ms(900), _ms(905)), 1);
      expect(waveform.peakBetween(_ms(905), _ms(2000)), 0);
      final trimmed = (await scan(source, _ms(500)).result)!;
      expect(trimmed.peakBetween(_ms(0), _ms(500)), 0.5);
    },
  );

  test('wider bins on long recordings keep the same source times', () async {
    const duration = Duration(hours: 3);
    final waveform = (await scan(source, duration).result)!;
    expect(waveform.peakBetween(_ms(100), _ms(101)), 0.5);
    expect(waveform.peakBetween(_ms(900), _ms(901)), 1);
    expect(waveform.peakBetween(_ms(1000), duration), 0);
  });

  Future<File> delayedRecording() async {
    final recording = File('${work.path}/delayed.mp4');
    final mux = await Process.run(ffmpeg.path, [
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=s=320x180:r=30:d=2',
      '-itsoffset',
      '0.5',
      '-i',
      source.path,
      '-c:v',
      'mjpeg',
      '-c:a',
      'aac',
      recording.path,
    ]);
    expect(mux.exitCode, 0, reason: mux.stderr.toString());
    return recording;
  }

  test('a delayed audio track stays on the original recording clock', () async {
    final recording = await delayedRecording();
    final waveform = (await scan(recording, _ms(2000)).result)!;
    expect(waveform.peakBetween(_ms(0), _ms(500)), 0);
    expect(waveform.peakBetween(_ms(590), _ms(610)), greaterThan(0.1));
    expect(waveform.peakBetween(_ms(1390), _ms(1410)), greaterThan(0.1));
  });

  test(
    'the exported AAC peaks match the waveform across curved ramps',
    () async {
      final recording = await delayedRecording();
      final engine = VideoEngine.withTools(
        ffmpeg: ffmpeg.path,
        ffprobe: ffmpeg.path.replaceFirst(
          RegExp(r'ffmpeg(\.exe)?$'),
          'ffprobe.exe',
        ),
        hardware: HardwareSupport.none,
        workspaceRoot: work,
      );
      final video = await engine.probe(recording.path);
      final waveform = (await scan(recording, video.duration).result)!;
      final map = TimeMap(
        start: _ms(200),
        end: _ms(1800),
        sourceFrame: video.sourceFrame,
        layers: [
          for (final (i, curve) in [
            SpeedCurve.easeIn,
            SpeedCurve.easeOut,
          ].indexed)
            Caption(
              id: i + 1,
              text: 'Speed Ramp',
              start: _ms(200 + 800 * i),
              end: _ms(1000 + 800 * i),
              timing: TimeEdit(
                kind: TimeKind.speedRamp,
                speed: .5,
                endSpeed: 2,
                curve: curve,
              ),
            ),
        ],
      );
      final output = File('${work.path}/ramps.mp4');
      final task = engine.encode(
        video: video,
        start: map.start,
        end: map.end,
        outputPath: output.path,
        timing: map.plan,
        plan: ExportPlan.forClip(
          duration: map.duration,
          frameSize: video.frameSize,
          frameRate: video.averageFrameRate,
          hasAudio: true,
        )!,
      );
      try {
        await task.result;
      } on VideoEncodingFailure catch (error) {
        fail(error.diagnostics);
      }
      final rendered = (await scan(output, map.duration).result)!;
      final window = (start: map.start, end: map.timelineEnd);
      final columns = waveformColumns(waveform, window, map, 200);
      for (final half in [0, 100]) {
        final peak = columns
            .skip(half)
            .take(100)
            .map((c) => c.peak)
            .reduce(math.max);
        final index = columns.indexWhere((c) => c.peak == peak, half);
        final center = window.timeAt((index + .5) / 200) - map.start;
        expect(peak, greaterThan(.1));
        expect(
          rendered.peakBetween(center - _ms(12), center + _ms(12)),
          greaterThan(.05),
        );
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'cancelling during startup releases the input before completing',
    () async {
      final task = scan(source, const Duration(hours: 3));
      task.cancel();
      task.cancel();
      expect(await task.result, isNull);
      await source.delete();
      expect(await scan(source, _ms(1000)).result, isNull);
    },
  );
}

/// One second of stereo PCM with an opposite-polarity impulse at 100 ms
/// and a full-scale negative sample in the right channel at 900 ms.
Future<void> _writeImpulses(File file) async {
  const dataBytes = 48000 * 4;
  final header = ByteData(44 + dataBytes);
  final bytes = header.buffer.asUint8List();
  bytes.setAll(0, 'RIFF'.codeUnits);
  bytes.setAll(8, 'WAVEfmt '.codeUnits);
  bytes.setAll(36, 'data'.codeUnits);
  header
    ..setUint32(4, dataBytes + 36, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 2, Endian.little)
    ..setUint32(24, 48000, Endian.little)
    ..setUint32(28, dataBytes, Endian.little)
    ..setUint16(32, 4, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, dataBytes, Endian.little)
    ..setInt16(44 + 4800 * 4, 16384, Endian.little)
    ..setInt16(44 + 4800 * 4 + 2, -16384, Endian.little)
    ..setInt16(44 + 43200 * 4 + 2, -32768, Endian.little);
  await file.writeAsBytes(bytes);
}
