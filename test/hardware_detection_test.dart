import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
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
    expect(hardware.basicEncoderFeatures, isFalse);
    expect(hardware.issue, isNull);
    expect(invocations, ['cuda', 'hevc_nvenc', 'hevc_nvenc basic', 'hevc_qsv']);
    // Detection runs once per engine.
    await engine.hardware;
    expect(invocations, hasLength(4));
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
    expect(invocations, [
      'cuda',
      'd3d11va',
      'hevc_nvenc',
      'hevc_qsv',
      'hevc_amf',
    ]);
  });

  test('NVENC without B-frame support passes with the basic options', () async {
    final engine = _engine(
      (arguments) => _Process(
        exitCode: switch (_describe(arguments)) {
          'cuda' || 'hevc_nvenc basic' => 0,
          _ => 1,
        },
      ),
    );

    final hardware = await engine.hardware;

    expect(hardware.encoder, HevcEncoder.nvenc);
    expect(hardware.basicEncoderFeatures, isTrue);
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

/// Names a probe by its device or encoder.
String _describe(List<String> arguments) {
  final device = arguments.indexOf('-init_hw_device');
  if (device >= 0) return arguments[device + 1].split('=').first;
  final codec = arguments[arguments.indexOf('-c:v') + 1];
  final bFrames = arguments.indexOf('-bf');
  return bFrames >= 0 && arguments[bFrames + 1] == '0' ? '$codec basic' : codec;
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

  final _exit = Completer<int>();
  final bool _canKill;
  bool killed = false;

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
    killed = true;
    if (!_canKill) return false;
    if (!_exit.isCompleted) _exit.complete(1);
    return true;
  }
}
