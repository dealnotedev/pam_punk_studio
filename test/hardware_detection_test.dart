import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/timeline_thumbnails.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  test('the first encoder that passes its test encode wins', () async {
    final invocations = <String>[];
    final engine = _engine((arguments) {
      final probe = _describe(arguments);
      invocations.add(probe);
      return _Process(exitCode: probe == 'hevc_qsv' || probe == 'cuda' ? 0 : 1);
    });

    final hardware = await engine.hardware;

    expect(hardware.encoder, HevcEncoder.qsv);
    expect(hardware.decoder, HardwareDecoder.cuda);
    expect(hardware.features, EncoderFeatures.full);
    expect(hardware.issue, isNull);
    expect(invocations, [
      'cuda',
      'hevc_nvenc',
      'hevc_nvenc reduced',
      'hevc_nvenc basic',
      'hevc_qsv',
    ]);
    // Detection runs once per engine.
    await engine.hardware;
    expect(invocations, hasLength(5));
  });

  test('an outdated NVIDIA driver is reported', () async {
    final invocations = <String>[];
    final engine = _engine((arguments) {
      final probe = _describe(arguments);
      invocations.add(probe);
      return _Process(
        exitCode: probe == 'd3d11va' ? 0 : 1,
        stderr: probe == 'hevc_nvenc'
            ? 'Driver does not support the required nvenc API version. '
                  'Required: 13.1 Found: 12.2\n'
                  'The minimum required Nvidia driver for nvenc is 610.00 '
                  'or newer\n'
            : 'Error\n',
      );
    });

    final hardware = await engine.hardware;

    expect(hardware.encoder, isNull);
    expect(hardware.decoder, HardwareDecoder.d3d11va);
    expect(hardware.issue, HardwareIssue.nvidiaDriverOutdated);
    // Smaller NVENC option sets cannot help with an outdated driver.
    expect(invocations, [
      'cuda',
      'd3d11va',
      'hevc_nvenc',
      'hevc_qsv',
      'hevc_qsv reduced',
      'hevc_amf',
    ]);
  });

  test('encoders fall back to smaller option sets', () async {
    for (final (passing, encoder, features) in [
      ('hevc_nvenc reduced', HevcEncoder.nvenc, EncoderFeatures.reduced),
      ('hevc_nvenc basic', HevcEncoder.nvenc, EncoderFeatures.basic),
      ('hevc_qsv reduced', HevcEncoder.qsv, EncoderFeatures.reduced),
    ]) {
      final engine = _engine(
        (arguments) => _Process(
          exitCode: switch (_describe(arguments)) {
            'cuda' => 0,
            final probe => probe == passing ? 0 : 1,
          },
        ),
      );

      final hardware = await engine.hardware;

      expect(hardware.encoder, encoder, reason: passing);
      expect(hardware.features, features, reason: passing);
    }
  });

  test(
    'a probe that stops responding is killed and counts as a failure',
    () async {
      final hung = _Process.hung();
      final engine = _engine(
        (arguments) => switch (_describe(arguments)) {
          'cuda' => hung,
          'd3d11va' || 'hevc_amf' => _Process(exitCode: 0),
          _ => _Process(exitCode: 1),
        },
        probeTimeout: const Duration(milliseconds: 50),
      );

      final hardware = await engine.hardware;

      expect(hung.killed, isTrue);
      expect(hardware.decoder, HardwareDecoder.d3d11va);
      expect(hardware.encoder, HevcEncoder.amf);
    },
  );

  test('a probe that cannot be killed times out and falls back', () async {
    final hung = _Process.hung(canKill: false);
    final engine = _engine(
      (arguments) => switch (_describe(arguments)) {
        'cuda' => hung,
        'd3d11va' || 'hevc_nvenc' => _Process(),
        _ => _Process(exitCode: 1),
      },
      probeTimeout: const Duration(milliseconds: 50),
    );

    final hardware = await engine.hardware.timeout(const Duration(seconds: 2));

    expect(hung.killed, isTrue);
    expect(hardware.decoder, HardwareDecoder.d3d11va);
    expect(hardware.encoder, HevcEncoder.nvenc);
  });

  test('the probe deadline also covers draining its output pipes', () async {
    final stdout = StreamController<List<int>>();
    final stderr = StreamController<List<int>>();
    addTearDown(() async {
      await Future.wait([stdout.close(), stderr.close()]);
    });
    final exited = _Process.exitedWithOpenPipes(
      stdout: stdout.stream,
      stderr: stderr.stream,
    );
    final engine = _engine(
      (arguments) => switch (_describe(arguments)) {
        'cuda' => exited,
        'd3d11va' || 'hevc_nvenc' => _Process(),
        _ => _Process(exitCode: 1),
      },
      probeTimeout: const Duration(milliseconds: 50),
    );

    final hardware = await engine.hardware.timeout(const Duration(seconds: 2));

    expect(hardware.decoder, HardwareDecoder.d3d11va);
    expect(hardware.encoder, HevcEncoder.nvenc);
    expect(stdout.hasListener, isFalse);
    expect(stderr.hasListener, isFalse);
  });

  test(
    'timeline JPEGs keep the display aspect ratio without padding',
    () async {
      late String filter;
      final engine = _engine((arguments) {
        filter = arguments[arguments.indexOf('-vf') + 1];
        return _Process(stdout: const [0xFF, 0xD8, 0xFF, 0xD9]);
      });

      await engine.thumbnail('clip.mp4');
      expect(filter, contains('force_original_aspect_ratio=decrease'));
      expect(filter, contains('reset_sar=1'));
      expect(filter, isNot(contains('pad=')));
    },
  );

  group('encoding frames', () {
    const video = VideoInfo(
      path: 'clip.mp4',
      duration: Duration(seconds: 30),
      videoDelay: Duration(seconds: 1),
      hasAudio: true,
      frameSize: (width: 3840, height: 2160),
      averageFrameRate: 25,
    );
    const jpeg = [0xFF, 0xD8, 0xFF, 0xD9];
    const start = Duration(seconds: 5);
    const end = Duration(seconds: 13);
    final plan = VideoEngine.planExport(video, end - start)!;

    test(
      'the starting frame varies by export and stays fixed within it',
      () async {
        final times = <String>[];
        final engine = _engine((args) {
          times.add(args[args.indexOf('-ss') + 1]);
          return _Process(stdout: jpeg);
        });
        for (final offset in [.25, .25, .75]) {
          await engine.encodingFrame(
            video: video,
            start: start,
            end: end,
            plan: plan,
            frameOffset: offset,
            attempt: 1,
            cancellation: ThumbnailCancellation(),
          );
        }
        expect(times, ['7.000000', '7.000000', '11.000000']);
      },
    );

    test(
      'hardware and software retries sample different trimmed frames',
      () async {
        final times = <double>[];
        final engine = _engine((args) {
          times.add(double.parse(args[args.indexOf('-ss') + 1]));
          expect(args[args.indexOf('-frames:v') + 1], '1');
          return _Process(stdout: jpeg);
        });
        const attempts = VideoEngine.maxAttempts * 2;
        for (var attempt = 1; attempt <= attempts; attempt++) {
          final still = await engine.encodingFrame(
            video: video,
            start: start,
            end: end,
            plan: plan,
            frameOffset: .92,
            attempt: attempt,
            cancellation: ThumbnailCancellation(),
          );
          expect(still, jpeg);
        }
        expect(times.toSet(), hasLength(attempts));
        expect(times, everyElement(inClosedOpenRange(5, 13)));
        for (var i = 1; i < times.length; i++) {
          expect((times[i] - times[i - 1]).abs(), greaterThan(2));
        }
      },
    );

    test(
      'a short trim skips the leading audio gap and uses both frames',
      () async {
        final times = <String>{};
        final engine = _engine((args) {
          times.add(args[args.indexOf('-ss') + 1]);
          return _Process(stdout: jpeg);
        });
        for (var attempt = 1; attempt <= 2; attempt++) {
          await engine.encodingFrame(
            video: video,
            start: Duration.zero,
            end: const Duration(milliseconds: 1080),
            plan: plan,
            frameOffset: .75,
            attempt: attempt,
            cancellation: ThumbnailCancellation(),
          );
        }
        expect(times, {'1.000000', '1.040000'});
      },
    );

    test('a positioned portrait crop precedes the preview downscale', () async {
      late String filter;
      final engine = _engine((args) {
        filter = args[args.indexOf('-vf') + 1];
        return _Process(stdout: jpeg);
      });
      await engine.encodingFrame(
        video: video,
        start: start,
        end: end,
        plan: VideoEngine.planExport(
          video,
          end - start,
          crop: VideoCrop.vertical.positioned(.25, .5),
        )!,
        frameOffset: .5,
        attempt: 1,
        cancellation: ThumbnailCancellation(),
      );
      expect(
        filter,
        contains(
          'crop=w=round(iw*1206/3840):h=round(ih*2144/2160):'
          'x=round(iw*659/3840):y=round(ih*8/2160):exact=1,scale=540:960',
        ),
      );
      expect(filter, contains('reset_sar=1'));
    });

    test('cancelling an outstanding read terminates its decoder', () async {
      final running = Completer<void>();
      final process = _Process.hung();
      final engine = _engine((_) {
        running.complete();
        return process;
      });
      final cancellation = ThumbnailCancellation();
      final still = engine.encodingFrame(
        video: video,
        start: start,
        end: end,
        plan: plan,
        frameOffset: .5,
        attempt: 1,
        cancellation: cancellation,
      );
      await running.future;
      cancellation.cancel();
      expect(await still, isNull);
      expect(process.killed, isTrue);
    });
  });

  test('frames of AV1 sources are read on the GPU first', () async {
    final invocations = <List<String>>[];
    final engine = VideoEngine.withTools(
      ffmpeg: 'ffmpeg',
      ffprobe: 'ffprobe',
      hardware: const HardwareSupport(decoder: HardwareDecoder.cuda),
      startEncodeProcess: (_, arguments, {workingDirectory}) async {
        invocations.add(arguments);
        // The software decoder rejects this source.
        final hardwareDecode = arguments.contains('-hwaccel');
        return _Process(
          exitCode: hardwareDecode ? 0 : 1,
          stdout: hardwareDecode ? const [0xFF, 0xD8, 0xFF, 0xD9] : const [],
        );
      },
    );

    final av1 = await engine.thumbnail('clip.mp4', codec: 'av1');
    expect(av1, isNotNull);
    expect(invocations.single, contains('-hwaccel'));

    invocations.clear();
    final h264 = await engine.thumbnail('clip.mp4', codec: 'h264');
    expect(h264, isNotNull);
    expect(invocations, hasLength(2));
    expect(invocations.first, isNot(contains('-hwaccel')));
    expect(invocations.last, contains('-hwaccel'));
  });

  test('cancelling a thumbnail closes its pipes and waits for exit', () async {
    final stdout = StreamController<List<int>>();
    final stderr = StreamController<List<int>>();
    addTearDown(() {
      stdout.close().ignore();
      stderr.close().ignore();
    });
    final reading = Completer<void>();
    stdout.onListen = reading.complete;
    final process = _Process.pendingExit(
      stdout: stdout.stream,
      stderr: stderr.stream,
    );
    var starts = 0;
    final engine = VideoEngine.withTools(
      ffmpeg: 'ffmpeg',
      ffprobe: 'ffprobe',
      hardware: const HardwareSupport(decoder: HardwareDecoder.cuda),
      startEncodeProcess: (_, _, {workingDirectory}) async {
        starts++;
        return process;
      },
    );

    final cancellation = ThumbnailCancellation();
    var completed = false;
    final thumbnail = engine
        .thumbnail('clip.mp4', cancellation: cancellation)
        .whenComplete(() => completed = true);
    await reading.future;
    cancellation.cancel();
    await process.whenKilled;

    expect(completed, isFalse);
    expect(stdout.hasListener, isFalse);
    expect(stderr.hasListener, isFalse);
    process.finish(1);
    expect(await thumbnail, isNull);
    expect(starts, 1);
  });

  test('cancelling during process startup kills the late thumbnail', () async {
    final process = _Process.hung();
    final starting = Completer<void>();
    final start = Completer<Process>();
    final engine = VideoEngine.withTools(
      ffmpeg: 'ffmpeg',
      ffprobe: 'ffprobe',
      hardware: HardwareSupport.none,
      startEncodeProcess: (_, _, {workingDirectory}) {
        starting.complete();
        return start.future;
      },
    );

    final cancellation = ThumbnailCancellation();
    var completed = false;
    final thumbnail = engine
        .thumbnail('clip.mp4', cancellation: cancellation)
        .whenComplete(() => completed = true);
    await starting.future;
    cancellation.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);

    start.complete(process);
    expect(await thumbnail, isNull);
    expect(process.killed, isTrue);
  });

  test(
    'cancelling a thumbnail leaves shared decoder detection running',
    () async {
      final probe = _Process.hung(canKill: false);
      final detecting = Completer<void>();
      var probes = 0;
      var jpegStarts = 0;
      final engine = _engine((arguments) {
        if (arguments.contains('mjpeg')) jpegStarts++;
        if (_describe(arguments) != 'cuda') return _Process();
        probes++;
        detecting.complete();
        return probe;
      });

      final cancellation = ThumbnailCancellation();
      final thumbnail = engine.thumbnail(
        'clip.mp4',
        codec: 'av1',
        cancellation: cancellation,
      );
      await detecting.future;
      cancellation.cancel();

      expect(await thumbnail.timeout(const Duration(seconds: 2)), isNull);
      expect(probe.killed, isFalse);
      probe.finish();
      expect((await engine.hardware).decoder, HardwareDecoder.cuda);
      expect(probes, 1);
      expect(jpegStarts, 0);
    },
  );
}

VideoEngine _engine(
  _Process Function(List<String> arguments) run, {
  Duration probeTimeout = const Duration(seconds: 10),
}) => VideoEngine.withTools(
  ffmpeg: 'ffmpeg',
  ffprobe: 'ffprobe',
  probeTimeout: probeTimeout,
  startEncodeProcess: (_, arguments, {workingDirectory}) async =>
      run(arguments),
);

/// Names a probe by its device, or by its encoder and option set.
String _describe(List<String> arguments) {
  final device = arguments.indexOf('-init_hw_device');
  if (device >= 0) return arguments[device + 1].split('=').first;
  String? argument(String name) {
    final index = arguments.indexOf(name);
    return index >= 0 ? arguments[index + 1] : null;
  }

  final codec = argument('-c:v')!;
  return switch (codec) {
    'hevc_nvenc' when argument('-bf') == '0' => '$codec basic',
    'hevc_nvenc' when argument('-tf_level') == null => '$codec reduced',
    'hevc_qsv' when argument('-low_power') == null => '$codec reduced',
    _ => codec,
  };
}

final class _Process implements Process {
  _Process({int exitCode = 0, List<int> stdout = const [], String stderr = ''})
    : stdout = Stream.value(stdout),
      stderr = Stream.value(utf8.encode(stderr)),
      _canKill = true {
    _exit.complete(exitCode);
  }

  /// A process that has not exited and may reject an attempt to kill it.
  _Process.hung({this._canKill = true})
    : stdout = const Stream.empty(),
      stderr = const Stream.empty();

  _Process.exitedWithOpenPipes({required this.stdout, required this.stderr})
    : _canKill = false {
    _exit.complete(0);
  }

  _Process.pendingExit({required this.stdout, required this.stderr})
    : _canKill = false;

  final _exit = Completer<int>();
  final _killed = Completer<void>();
  final bool _canKill;
  bool get killed => _killed.isCompleted;
  Future<void> get whenKilled => _killed.future;

  void finish([int code = 0]) => _exit.complete(code);

  @override
  Future<int> get exitCode => _exit.future;

  @override
  final Stream<List<int>> stdout;

  @override
  final Stream<List<int>> stderr;

  @override
  IOSink get stdin => throw UnsupportedError('FFmpeg does not read stdin');

  @override
  int get pid => 1;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!killed) _killed.complete();
    if (!_canKill) return false;
    if (!_exit.isCompleted) _exit.complete(1);
    return true;
  }
}
