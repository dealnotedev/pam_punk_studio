import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/export_session.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _clipDuration = Duration(seconds: 10);
const _video = VideoInfo(
  path: 'sample.mp4',
  duration: _clipDuration,
  hasAudio: true,
);
const _plan = ExportPlan(
  width: 1280,
  height: 720,
  frameRate: 30,
  videoBitRate: 5000000,
  audioBitRate: 128000,
  crf: 20,
);

void main() {
  late Directory outputDirectory;

  setUp(() async {
    outputDirectory = await Directory.systemTemp.createTemp('pam-punk-export-');
  });

  tearDown(() async {
    await outputDirectory.delete(recursive: true);
  });

  test('cancelling during preparation skips process startup', () async {
    final preparing = Completer<void>();
    final finishPreparation = Completer<void>();
    var launches = 0;
    final session = _session(
      outputDirectory,
      (_, _, {workingDirectory}) async {
        launches++;
        return _EncodeProcess()..finish();
      },
      prepare: () {
        preparing.complete();
        return finishPreparation.future;
      },
    );
    addTearDown(session.dispose);

    final started = session.start();
    await preparing.future;
    final cancelled = session.cancel();
    expect(session.status, ExportStatus.cancelling);
    finishPreparation.complete();
    await Future.wait([started, cancelled]);

    expect(session.status, ExportStatus.cancelled);
    expect(launches, 0);
    expect(await outputDirectory.list().toList(), isEmpty);
  });

  test(
    'cancellation during process launch waits for exit and cleanup',
    () async {
      final launching = Completer<Directory>();
      final startProcess = Completer<Process>();
      final process = _EncodeProcess(
        progress: 'out_time_us=5000000\nprogress=continue\n',
      );
      final session = _session(outputDirectory, (_, _, {workingDirectory}) {
        launching.complete(Directory(workingDirectory!));
        return startProcess.future;
      });
      addTearDown(session.dispose);

      final started = session.start();
      final work = await launching.future;
      final partial = File.fromUri(work.uri.resolve('partial.mp4'));
      await partial.writeAsString('unfinished encode');
      final progressBeforeCancellation = session.progress;
      bool? cleanedWhenCancellationFinished;
      final cancelled = session.cancel().then((_) {
        cleanedWhenCancellationFinished = !work.existsSync();
      });
      expect(session.status, ExportStatus.cancelling);

      startProcess.complete(process);
      await process.killed.future;
      expect(session.status, ExportStatus.cancelling);
      expect(await partial.exists(), isTrue);
      expect(cleanedWhenCancellationFinished, isNull);

      process.finish(1);
      await Future.wait([started, cancelled]);

      expect(session.status, ExportStatus.cancelled);
      expect(session.progress, same(progressBeforeCancellation));
      expect(session.output, isNull);
      expect(cleanedWhenCancellationFinished, isTrue);
      expect(await work.exists(), isFalse);
      expect(await outputDirectory.list().toList(), isEmpty);
    },
  );

  test(
    'oversized exports retry in two passes and publish the final file',
    () async {
      final invocations = <List<String>>[];
      final publishedDuringEncoding = <File>[];
      final progressEvents = <EncodeProgress>[];
      final session = _session(outputDirectory, (
        _,
        arguments, {
        workingDirectory,
      }) async {
        invocations.add(arguments);
        publishedDuringEncoding.addAll(
          outputDirectory.listSync().whereType<File>(),
        );
        final work = Directory(workingDirectory!);
        if (arguments[arguments.length - 2] == 'mp4') {
          final candidate = File.fromUri(work.uri.resolve(arguments.last));
          if (invocations.length < 5) {
            final oversized = candidate.openSync(mode: FileMode.write);
            try {
              oversized.truncateSync(ExportPlan.maxOutputBytes + 4096);
            } finally {
              oversized.closeSync();
            }
          } else {
            candidate.writeAsStringSync('final encode');
          }
        } else {
          File.fromUri(work.uri.resolve('pass.stats'))
              .writeAsStringSync('encoder statistics');
        }
        return _EncodeProcess(
          progress: 'out_time_us=5000000\nspeed=1.5x\nprogress=continue\n',
        )..finish();
      });
      addTearDown(session.dispose);
      session.addListener(() {
        final progress = session.progress;
        if (progress != null) progressEvents.add(progress);
      });

      await session.start();

      expect(session.status, ExportStatus.succeeded);
      expect(invocations, hasLength(5));
      expect(invocations.first, contains('-crf'));
      expect(
        invocations
            .skip(1)
            .map((arguments) => _argument(arguments, '-x265-params')),
        [
          'pass=1:stats=pass-2',
          'pass=2:stats=pass-2',
          'pass=1:stats=pass-3',
          'pass=2:stats=pass-3',
        ],
      );
      final fallbackBitRate = int.parse(_argument(invocations[1], '-b:v'));
      final reducedBitRate = int.parse(_argument(invocations[3], '-b:v'));
      expect(fallbackBitRate, _plan.videoBitRate);
      expect(reducedBitRate, lessThan(fallbackBitRate));
      expect(
        progressEvents
            .where((event) => event.speed == '1.5x' && event.fraction == 0.5)
            .map((event) => (event.attempt, event.pass, event.passCount)),
        containsAllInOrder([
          (1, 1, 1),
          (2, 1, 2),
          (2, 2, 2),
          (3, 1, 2),
          (3, 2, 2),
        ]),
      );
      expect(session.progress?.plan?.videoBitRate, reducedBitRate);
      expect(publishedDuringEncoding, isEmpty);
      final output = session.output!;
      expect(await output.readAsString(), 'final encode');
      expect(await outputDirectory.list().map((entry) => entry.path).toList(), [
        output.path,
      ]);
    },
  );

  test('encoder failure removes partial output and temporary files', () async {
    final session = _session(outputDirectory, (
      _,
      arguments, {
      workingDirectory,
    }) async {
      final work = Directory(workingDirectory!);
      File.fromUri(work.uri.resolve(arguments.last))
          .writeAsStringSync('unfinished encode');
      File.fromUri(work.uri.resolve('pass.stats'))
          .writeAsStringSync('encoder statistics');
      return _EncodeProcess(diagnostics: 'encoder error\n')..finish(1);
    });
    addTearDown(session.dispose);

    await session.start();

    expect(session.status, ExportStatus.failed);
    expect(
      session.error,
      isA<VideoEncodingFailure>()
          .having((error) => error.exitCode, 'exit code', 1)
          .having((error) => error.diagnostics, 'diagnostics', 'encoder error'),
    );
    expect(session.output, isNull);
    expect(await outputDirectory.list().toList(), isEmpty);
  });
}

ExportSession _session(
  Directory outputDirectory,
  EncodeProcessStarter startProcess, {
  Future<void> Function()? prepare,
}) => ExportSession.forClip(
  engine: VideoEngine.withTools(
    ffmpeg: 'ffmpeg',
    ffprobe: 'ffprobe',
    startEncodeProcess: startProcess,
  ),
  video: _video,
  start: Duration.zero,
  end: _clipDuration,
  plan: _plan,
  outputDirectory: outputDirectory,
  prepare: prepare,
);

String _argument(List<String> arguments, String option) =>
    arguments[arguments.indexOf(option) + 1];

final class _EncodeProcess implements Process {
  _EncodeProcess({String progress = '', String diagnostics = ''})
    : stdout = Stream.value(utf8.encode(progress)),
      stderr = Stream.value(utf8.encode(diagnostics));

  final killed = Completer<void>();
  final _exit = Completer<int>();

  void finish([int exitCode = 0]) => _exit.complete(exitCode);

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
    if (!killed.isCompleted) killed.complete();
    return true;
  }
}
