import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/l10n/app_localizations_en.dart';
import 'package:pam_punk_studio/src/app/ui/localized_failure.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/export_session.dart';
import 'package:pam_punk_studio/src/export/frame_interpolation.dart';
import 'package:pam_punk_studio/src/media/export_workspace.dart';
import 'package:pam_punk_studio/src/media/time_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_studio/src/media/video_effects.dart';

const _clipDuration = Duration(seconds: 10);
const _video = VideoInfo(
  path: 'sample.mp4',
  duration: _clipDuration,
  hasAudio: true,
);
const _gpuVideo = VideoInfo(
  path: 'sample.mp4',
  duration: _clipDuration,
  hasAudio: true,
  frameSize: (width: 3840, height: 2160),
  codedFrameSize: (width: 3840, height: 2160),
  averageFrameRate: 60,
  videoCodec: 'av1',
);
const _plan = ExportPlan(
  width: 1280,
  height: 720,
  frameRate: 30,
  videoBitRate: 5000000,
  audioBitRate: 128000,
  crf: 20,
);
const _gpuPlan = ExportPlan(
  width: 1920,
  height: 1080,
  frameRate: 60,
  videoBitRate: 7000000,
  audioBitRate: 128000,
  encoder: HevcEncoder.nvenc,
);
const _nvidia = HardwareSupport(
  encoder: HevcEncoder.nvenc,
  decoder: HardwareDecoder.cuda,
);

void main() {
  late Directory outputDirectory;

  setUp(() async {
    outputDirectory = await Directory.systemTemp.createTemp('pam-punk-export-');
  });

  tearDown(() async {
    await outputDirectory.delete(recursive: true);
  });

  for (final format in AudioFormat.values) {
    test(
      '${format.name} exports once with its own filename and no video work',
      () async {
        const base = 'sample - 250-10000';
        final existing = File.fromUri(
          outputDirectory.uri.resolve('$base.${format.name}'),
        );
        await existing.writeAsString('keep');
        final calls = <List<String>>[];
        final session = ExportSession.forClip(
          engine: VideoEngine.withTools(
            ffmpeg: 'unused',
            ffprobe: 'unused',
            startEncodeProcess: (_, arguments, {workingDirectory}) async {
              calls.add(arguments);
              _writeOutput(arguments, workingDirectory!, oversized: true);
              return _EncodeProcess(
                progress: 'out_time_us=4875000\nprogress=continue\n',
              )..finish();
            },
          ),
          video: const VideoInfo(
            path: 'sample.mp4',
            duration: _clipDuration,
            hasAudio: true,
            colorTransfer: 'smpte2084',
          ),
          effects: VideoEffects(
            intervals: const [(start: Duration.zero, end: _clipDuration)],
            sample: (_) => fail('Audio should never render a video effect'),
          ),
          start: const Duration(milliseconds: 250),
          end: _clipDuration,
          plan: ExportPlan.forAudio(
            format: format,
            duration: _clipDuration,
            hasAudio: true,
          )!,
          outputDirectory: outputDirectory,
        );
        addTearDown(session.dispose);
        final stages = <EncodeStage>{};
        final progress = <double>{};
        session.addListener(() {
          stages.add(session.stage);
          if (session.progress case final value?) {
            progress.add(value.overallFraction);
          }
        });
        expect(session.readFrame, isNull);
        await session.start();
        expect(
          session.status,
          ExportStatus.succeeded,
          reason: '${session.error}',
        );
        expect(stages, isNot(contains(EncodeStage.detectingHardware)));
        expect(progress, contains(.5));
        expect(session.progress!.passCount, 1);
        expect(
          session.output!.uri.pathSegments.last,
          '$base (2).${format.name}',
        );
        expect(await existing.readAsString(), 'keep');
        expect(outputDirectory.listSync(), hasLength(2));
        final args = calls.single;
        expect(args, contains('-vn'));
        for (final option in ['-vf', '-c:v', '-hwaccel', '-an', '-movflags']) {
          expect(args, isNot(contains(option)));
        }
        expect(_argument(args, '-map'), '0:a:0');
        expect(_argument(args, '-ss'), '0.250000');
        expect(_argument(args, '-t'), '9.750000');
        expect(_argument(args, '-f'), format.name);
        expect(_argument(args, '-ar'), '48000');
        expect(_argument(args, '-ac'), '2');
        if (format == AudioFormat.mp3) {
          expect(_argument(args, '-c:a'), 'libmp3lame');
          expect(_argument(args, '-b:a'), '320000');
        } else {
          expect(_argument(args, '-c:a'), 'pcm_s16le');
          expect(_argument(args, '-rf64'), 'auto');
          expect(args, isNot(contains('-b:a')));
        }
      },
    );
  }

  test('a long WAV reserves space for the full PCM track', () async {
    const duration = Duration(hours: 7);
    final engine = VideoEngine.withTools(
      ffmpeg: 'unused',
      ffprobe: 'unused',
      availableBytes: (_) => 4 << 30,
    );
    final task = engine.encode(
      video: const VideoInfo(
        path: 'sample.mp4',
        duration: duration,
        hasAudio: true,
      ),
      start: Duration.zero,
      end: duration,
      plan: ExportPlan.forAudio(
        format: AudioFormat.wav,
        duration: duration,
        hasAudio: true,
      )!,
      outputPath: '${outputDirectory.path}/out.wav',
    );
    await expectLater(
      task.result,
      throwsA(
        isA<ExportSpaceFailure>().having(
          (error) => error.requiredBytes,
          'required bytes',
          greaterThanOrEqualTo(duration.inSeconds * 48000 * 4),
        ),
      ),
    );
    expect(outputDirectory.listSync(), isEmpty);
  });

  test('a short Nitro export reserves space for the encoder peak', () async {
    final session = ExportSession.forClip(
      engine: VideoEngine.withTools(
        ffmpeg: 'unused',
        ffprobe: 'unused',
        hardware: HardwareSupport.none,
        availableBytes: (_) => 64 << 20,
        startEncodeProcess: (_, arguments, {workingDirectory}) async {
          _writeOutput(arguments, workingDirectory!, bytes: 24_000_000);
          return _EncodeProcess()..finish();
        },
      ),
      video: _gpuVideo,
      start: Duration.zero,
      end: _clipDuration,
      plan: VideoEngine.planExport(
        _gpuVideo,
        _clipDuration,
        encoder: HevcEncoder.nvenc,
        discordUploadLimit: DiscordUploadLimit.gb1,
      )!,
      outputDirectory: outputDirectory,
    );
    addTearDown(session.dispose);
    await session.start();
    expect(session.status, ExportStatus.succeeded);
    expect(session.progress!.plan!.encoder, HevcEncoder.x265);
    expect(session.progress!.plan!.sizeLimitBytes, 1_000_000_000);
  });

  test(
    'Discord retries at exactly 50 MB and publishes below that limit',
    () async {
      final plan = VideoEngine.planExport(
        _gpuVideo,
        _clipDuration,
        encoder: HevcEncoder.nvenc,
        discordUploadLimit: DiscordUploadLimit.mb50,
      )!;
      var attempts = 0;
      final session = _session(
        outputDirectory,
        (_, arguments, {workingDirectory}) async {
          attempts++;
          _writeOutput(
            arguments,
            workingDirectory!,
            bytes: attempts == 1 ? 50_000_000 : 49_999_999,
          );
          return _EncodeProcess()..finish();
        },
        video: _gpuVideo,
        plan: plan,
        hardware: _nvidia,
      );
      addTearDown(session.dispose);
      await session.start();
      expect(session.status, ExportStatus.succeeded);
      expect(attempts, 2);
      expect(session.progress!.plan!.sizeLimitBytes, 50_000_000);
      expect(await session.output!.length(), 49_999_999);
    },
  );

  for (final encoder in [HevcEncoder.x265, HevcEncoder.nvenc]) {
    test(
      'phone ${encoder.name} retries above 48 MiB and accepts the exact limit',
      () async {
        const limit = 48 << 20;
        final plan = VideoEngine.planPhoneExport(
          _gpuVideo,
          _clipDuration,
          encoder: encoder,
          crop: VideoCrop.vertical,
        )!;
        final invocations = <List<String>>[];
        final session = _session(
          outputDirectory,
          (_, arguments, {workingDirectory}) async {
            invocations.add(arguments);
            _writeOutput(
              arguments,
              workingDirectory!,
              bytes: invocations.length == 1 ? limit + 1 : limit,
            );
            return _EncodeProcess()..finish();
          },
          video: _gpuVideo,
          plan: plan,
          hardware: _nvidia,
        );
        addTearDown(session.dispose);
        await session.start();

        expect(session.status, ExportStatus.succeeded);
        expect(await session.output!.length(), limit);
        expect(invocations, hasLength(encoder.isHardware ? 2 : 3));
        final result = session.progress!;
        expect(result.attempt, 2);
        expect(result.plan!.isPhone, isTrue);
        expect(result.plan!.encoder, encoder);
        expect(result.overallFraction, lessThan(1));
        for (final arguments in invocations) {
          expect(_argument(arguments, '-c:v'), encoder.codec);
          expect(
            _argument(arguments, '-vf'),
            contains('exact=1,scale=1080:1920:'),
          );
          if (arguments.contains('mp4')) {
            expect(_argument(arguments, '-tag:v'), 'hvc1');
            expect(_argument(arguments, '-movflags'), '+faststart');
            expect(_argument(arguments, '-c:a'), 'aac');
            expect(_argument(arguments, '-b:a'), '128000');
          }
        }
        if (encoder.isHardware) {
          expect(_argument(invocations.first, '-tier:v'), 'main');
          expect(
            int.parse(_argument(invocations.last, '-b:v')),
            lessThan(plan.hardwareRateControl.targetBitRate),
          );
        } else {
          expect(_argument(invocations.first, '-crf'), '18');
          expect(
            _argument(invocations.last, '-x265-params'),
            contains('pass=2'),
          );
        }
      },
    );
  }

  test(
    'a phone export keeps the 48 MiB policy when GPU retries run out',
    () async {
      final plan = VideoEngine.planPhoneExport(
        _gpuVideo,
        _clipDuration,
        encoder: HevcEncoder.nvenc,
      )!;
      final encoders = <String>[];
      final session = _session(
        outputDirectory,
        (_, arguments, {workingDirectory}) async {
          final encoder = _argument(arguments, '-c:v');
          encoders.add(encoder);
          _writeOutput(
            arguments,
            workingDirectory!,
            bytes: encoder == 'hevc_nvenc' ? (48 << 20) + 1 : 32 << 20,
          );
          return _EncodeProcess()..finish();
        },
        video: _gpuVideo,
        plan: plan,
        hardware: _nvidia,
      );
      addTearDown(session.dispose);
      await session.start();

      expect(encoders, [
        ...List.filled(VideoEngine.maxAttempts, 'hevc_nvenc'),
        'libx265',
      ]);
      expect(session.status, ExportStatus.succeeded);
      expect(await session.output!.length(), 32 << 20);
      expect(session.progress!.plan!.isPhone, isTrue);
      expect(session.progress!.plan!.encoder, HevcEncoder.x265);
      expect(session.progress!.plan!.crf, 18);
    },
  );

  test(
    'no oversized phone candidate is published after the final retry',
    () async {
      final session = _session(
        outputDirectory,
        (_, arguments, {workingDirectory}) async {
          _writeOutput(arguments, workingDirectory!, bytes: (48 << 20) + 1);
          return _EncodeProcess()..finish();
        },
        video: _gpuVideo,
        plan: VideoEngine.planPhoneExport(_gpuVideo, _clipDuration)!,
      );
      addTearDown(session.dispose);
      await session.start();

      expect(session.status, ExportStatus.failed);
      expect(session.error, VideoFailure.fileSizeLimit);
      expect(session.progress!.plan!.isPhone, isTrue);
      expect(session.progress!.attempt, VideoEngine.maxAttempts);
      expect(session.output, isNull);
      expect(await outputDirectory.list().toList(), isEmpty);
    },
  );

  for (final (crop, dimensions, x, y) in [
    (null, '1920:1080', 0, 0),
    (VideoCrop.vertical, '1080:1920', 1317, 8),
    (VideoCrop.square.positioned(.75, .5), '1080:1080', 1260, 0),
    (VideoCrop.wide, '1920:1080', 0, 0),
  ]) {
    final name = crop?.aspectRatioLabel ?? 'original';
    for (final (speed, encoder) in [
      ('Quality', HevcEncoder.x265),
      ('Fast', HevcEncoder.nvenc),
    ]) {
      test(
        'TikTok $name $speed encodes in one pass above the Discord limit',
        () async {
          final plan = VideoEngine.planTikTokExport(
            video: _gpuVideo,
            duration: _clipDuration,
            encoder: encoder,
            crop: crop,
          )!;
          final invocations = <List<String>>[];
          final session = _session(
            outputDirectory,
            (_, arguments, {workingDirectory}) async {
              invocations.add(arguments);
              _writeOutput(arguments, workingDirectory!, oversized: true);
              return _EncodeProcess()..finish();
            },
            video: _gpuVideo,
            plan: plan,
            hardware: _nvidia,
          );
          addTearDown(session.dispose);
          await session.start();

          expect(session.status, ExportStatus.succeeded);
          expect(
            session.output!.lengthSync(),
            greaterThan(DiscordUploadLimit.mb20.bytes),
          );
          final arguments = invocations.single;
          expect(_argument(arguments, '-c:v'), encoder.codec);
          expect(_argument(arguments, '-tag:v'), 'hvc1');
          expect(_argument(arguments, '-c:a'), 'aac');
          expect(_argument(arguments, '-b:a'), '256000');
          expect(_argument(arguments, '-hwaccel'), 'cuda');
          final filter = _argument(arguments, '-vf');
          expect(filter, contains('fps=60,'));
          if (crop != null) {
            // NV12 chroma must be separated before the odd x offset of 1317
            // used by the vertical crop, even when encoding back to NV12.
            expect(filter, contains('trim=start=0,format=yuv420p,crop='));
            expect(
              filter,
              contains('x=round(iw*$x/3840):y=round(ih*$y/2160):'),
            );
            expect(
              filter,
              contains('exact=1,scale=$dimensions:flags=lanczos,setsar=1'),
            );
            expect(filter, isNot(contains('pad=')));
            expect(filter, isNot(contains('scale_cuda')));
            expect(arguments, isNot(contains('-hwaccel_output_format')));
            expect(
              _argument(arguments, '-pix_fmt'),
              encoder.isHardware ? 'nv12' : 'yuv420p',
            );
          } else {
            expect(filter, isNot(contains('crop=')));
            expect(
              filter,
              contains(
                encoder.isHardware
                    ? 'scale_cuda=w=1920:h=1080'
                    : 'pad=$dimensions:',
              ),
            );
          }
          if (encoder.isHardware) {
            final rates = plan.hardwareRateControl;
            expect(_argument(arguments, '-rc'), 'vbr');
            expect(_argument(arguments, '-tier:v'), 'main');
            expect(
              _argument(arguments, '-level:v'),
              name == '1:1' ? '5' : '5.1',
            );
            expect(_argument(arguments, '-b:v'), '${rates.targetBitRate}');
            expect(_argument(arguments, '-maxrate'), '${rates.maxBitRate}');
            expect(_argument(arguments, '-bufsize'), '${rates.bufferBits}');
            expect(arguments, isNot(contains('-crf')));
          } else {
            expect(_argument(arguments, '-crf'), '14');
            expect(
              _argument(arguments, '-x265-params'),
              contains('high-tier=1'),
            );
            expect(_argument(arguments, '-preset'), 'slow');
            expect(_argument(arguments, '-maxrate'), '100000000');
            expect(_argument(arguments, '-bufsize'), '50000000');
            expect(arguments, isNot(contains('-b:v')));
          }
          expect(session.progress!.passCount, 1);
          expect(session.progress!.plan, same(plan));
          expect(session.progress!.overallFraction, .99);
        },
      );
    }

    for (final (issue, hardware) in [
      ('missing', HardwareSupport.none),
      ('failing', const HardwareSupport(encoder: HevcEncoder.nvenc)),
    ]) {
      test(
        'a $issue GPU encoder preserves TikTok $name on CPU fallback',
        () async {
          final plan = VideoEngine.planTikTokExport(
            video: _gpuVideo,
            duration: _clipDuration,
            encoder: HevcEncoder.nvenc,
            crop: crop,
          )!;
          final invocations = <List<String>>[];
          final session = _session(
            outputDirectory,
            (_, arguments, {workingDirectory}) async {
              invocations.add(arguments);
              if (arguments.contains('hevc_nvenc')) {
                return _EncodeProcess()..finish(1);
              }
              _writeOutput(arguments, workingDirectory!, oversized: true);
              return _EncodeProcess()..finish();
            },
            video: _gpuVideo,
            plan: plan,
            hardware: hardware,
          );
          addTearDown(session.dispose);
          await session.start();

          expect(session.status, ExportStatus.succeeded);
          expect(invocations.map((args) => _argument(args, '-c:v')), [
            if (hardware.encoder != null) 'hevc_nvenc',
            'libx265',
          ]);
          final fallback = session.progress!.plan!;
          expect(fallback.isTikTok, isTrue);
          expect(fallback.encoder, HevcEncoder.x265);
          expect(fallback.sizeLimitBytes, 4_000_000_000);
          expect(fallback.crop, crop);
          final filter = _argument(invocations.last, '-vf');
          expect(
            filter,
            contains(
              crop == null ? 'pad=$dimensions:' : 'exact=1,scale=$dimensions:',
            ),
          );
          expect(_argument(invocations.last, '-crf'), '14');
          expect(_argument(invocations.last, '-b:a'), '256000');
        },
      );
    }
  }

  test('cancelling during cleanup withholds the TikTok upload file', () async {
    final started = Completer<void>();
    final cleanup = Completer<File>();
    final session = ExportSession(
      sourceName: _gpuVideo.path,
      plan: VideoEngine.planTikTokExport(
        video: _gpuVideo,
        duration: _clipDuration,
        encoder: HevcEncoder.x265,
      )!,
      startEncoding: (_) {
        started.complete();
        return _FinalizingTask(cleanup.future);
      },
    );
    addTearDown(session.dispose);

    final finished = session.start();
    await started.future;
    final cancelled = session.cancel();
    expect(session.status, ExportStatus.cancelling);
    cleanup.complete(File.fromUri(outputDirectory.uri.resolve('clip.mp4')));
    await Future.wait([finished, cancelled]);

    expect(session.status, ExportStatus.cancelled);
    expect(session.output, isNull);
    expect(session.error, isNull);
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
    'oversized exports retry in two passes and then repeat only pass two',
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
        _writeOutput(
          arguments,
          workingDirectory!,
          oversized: invocations.length < 4,
        );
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
      expect(invocations, hasLength(4));
      expect(_argument(invocations.first, '-crf'), '20');
      expect(_argument(invocations.first, '-maxrate'), '4761904');
      expect(_argument(invocations.first, '-bufsize'), '2380952');
      expect(_argument(invocations.first, '-x265-params'), 'high-tier=0');
      expect(
        invocations.map((arguments) => _argument(arguments, '-c:v')),
        everyElement('libx265'),
      );
      expect(
        invocations.map((arguments) => _argument(arguments, '-preset')),
        everyElement('slow'),
      );
      for (final arguments in invocations.skip(1)) {
        expect(arguments, isNot(contains('-maxrate')));
        expect(arguments, isNot(contains('-bufsize')));
      }
      // The fast first pass runs once. A size retry reuses its statistics.
      expect(session.frameAttempt, 3);
      expect(
        progressEvents
            .where((event) => event.fraction == .5)
            .map((event) => event.attemptFraction),
        [.5, .125, .625, .5],
      );
      expect(
        progressEvents.firstWhere((e) => e.attempt == 3).attemptFraction,
        0,
      );
      expect(
        invocations
            .skip(1)
            .map((arguments) => _argument(arguments, '-x265-params')),
        [
          'pass=1:stats=x265-pass.log:slow-firstpass=0:high-tier=0',
          'pass=2:stats=x265-pass.log:high-tier=0',
          'pass=2:stats=x265-pass.log:high-tier=0',
        ],
      );
      expect(invocations[1].last, Platform.isWindows ? 'NUL' : '/dev/null');
      // Only output passes carry audio. Both passes keep a constant frame
      // rate, because x265 rejects statistics for a different frame count.
      expect(invocations[1], contains('-an'));
      expect(invocations[1], isNot(contains('-af')));
      expect(_argument(invocations[2], '-af'), 'atrim=start=0');
      expect(
        invocations.map((arguments) => _argument(arguments, '-fps_mode')),
        everyElement('cfr'),
      );
      final fallbackBitRate = int.parse(_argument(invocations[1], '-b:v'));
      expect(_argument(invocations[2], '-b:v'), '$fallbackBitRate');
      final reducedBitRate = int.parse(_argument(invocations[3], '-b:v'));
      expect(fallbackBitRate, _plan.videoBitRate);
      expect(reducedBitRate, lessThan(fallbackBitRate));
      expect(
        progressEvents
            .where((event) => event.speed == '1.5x' && event.fraction == 0.5)
            .map((event) => (event.attempt, event.pass, event.passCount)),
        containsAllInOrder([(1, 1, 1), (2, 1, 2), (2, 2, 2), (3, 2, 2)]),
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

  test(
    'x265 reads frames from the hardware decoder and fixes the frame start',
    () async {
      final invocations = <List<String>>[];
      final session = _session(
        outputDirectory,
        (_, arguments, {workingDirectory}) async {
          invocations.add(arguments);
          _writeOutput(arguments, workingDirectory!);
          return _EncodeProcess()..finish();
        },
        hardware: _nvidia,
        start: const Duration(seconds: 1),
      );
      addTearDown(session.dispose);

      await session.start();

      expect(session.status, ExportStatus.succeeded);
      final arguments = invocations.single;
      expect(_argument(arguments, '-hwaccel'), 'cuda');
      expect(arguments, isNot(contains('-hwaccel_output_format')));
      expect(arguments.indexOf('-hwaccel'), lessThan(arguments.indexOf('-i')));
      expect(
        _argument(arguments, '-vf'),
        startsWith(
          'setpts=PTS-STARTPTS+round(STARTPTS*TB*(30))/((30)*TB),fps=30,trim=start=0,scale=',
        ),
      );
      expect(_argument(arguments, '-pix_fmt'), 'yuv420p');
      expect(_argument(arguments, '-fps_mode'), 'cfr');
      // The keyframe pre-roll is kept, aligned, and trimmed on both streams.
      final seek = arguments.indexOf('-noaccurate_seek');
      expect(seek, greaterThanOrEqualTo(0));
      expect(seek, lessThan(arguments.indexOf('-ss')));
      expect(arguments.indexOf('-ss'), lessThan(arguments.indexOf('-i')));
      expect(_argument(arguments, '-af'), 'atrim=start=0');
    },
  );

  test('a failing hardware decoder falls back to CPU decoding', () async {
    final invocations = <List<String>>[];
    final session = _session(outputDirectory, (
      _,
      arguments, {
      workingDirectory,
    }) async {
      invocations.add(arguments);
      if (arguments.contains('-hwaccel')) {
        return _EncodeProcess(diagnostics: 'decoder error\n')..finish(1);
      }
      _writeOutput(arguments, workingDirectory!);
      return _EncodeProcess()..finish();
    }, hardware: _nvidia);
    addTearDown(session.dispose);

    await session.start();

    expect(session.status, ExportStatus.succeeded);
    expect(invocations, hasLength(2));
    expect(invocations.first, contains('-hwaccel'));
    expect(invocations.last, isNot(contains('-hwaccel')));
    expect(_argument(invocations.last, '-crf'), '20');
  });

  test('GPU exports decode, scale, and encode on the GPU', () async {
    final invocations = <List<String>>[];
    final progressEvents = <EncodeProgress>[];
    final session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        invocations.add(arguments);
        _writeOutput(arguments, workingDirectory!);
        return _EncodeProcess(
          progress: 'out_time_us=5000000\nspeed=4.2x\nprogress=continue\n',
        )..finish();
      },
      video: _gpuVideo,
      plan: _gpuPlan,
      hardware: _nvidia,
    );
    addTearDown(session.dispose);
    session.addListener(() {
      if (session.progress case final progress?) progressEvents.add(progress);
    });

    await session.start();

    expect(session.status, ExportStatus.succeeded);
    final arguments = invocations.single;
    expect(_argument(arguments, '-hwaccel'), 'cuda');
    expect(_argument(arguments, '-hwaccel_output_format'), 'cuda');
    expect(
      _argument(arguments, '-vf'),
      'setpts=PTS-STARTPTS+round(STARTPTS*TB*(60))/((60)*TB),fps=60,trim=start=0,'
      'scale_cuda=w=1920:h=1080:interp_algo=lanczos:format=nv12:reset_sar=1',
    );
    expect(_argument(arguments, '-c:v'), 'hevc_nvenc');
    expect(_argument(arguments, '-b:v'), '7000000');
    expect(_argument(arguments, '-maxrate'), '14000000');
    expect(_argument(arguments, '-bf'), '4');
    expect(_argument(arguments, '-lookahead_level'), 'auto');
    expect(_argument(arguments, '-tf_level'), '4');
    expect(_argument(arguments, '-profile:v'), 'main');
    expect(_argument(arguments, '-tier:v'), 'main');
    expect(_argument(arguments, '-level:v'), '4.1');
    expect(_argument(arguments, '-tag:v'), 'hvc1');
    expect(arguments, isNot(contains('-pix_fmt')));
    expect(arguments, isNot(contains('-x265-params')));
    expect(
      progressEvents
          .where((event) => event.fraction == 0.5)
          .map((event) => (event.attempt, event.pass, event.passCount)),
      [(1, 1, 1)],
    );
    expect(progressEvents.last.plan?.encoder, HevcEncoder.nvenc);
  });

  test(
    'adding padding for a different aspect ratio keeps every frame on the GPU',
    () async {
      final invocations = <List<String>>[];
      final session = _session(
        outputDirectory,
        (_, arguments, {workingDirectory}) async {
          invocations.add(arguments);
          _writeOutput(arguments, workingDirectory!);
          return _EncodeProcess()..finish();
        },
        video: const VideoInfo(
          path: 'sample.mp4',
          duration: _clipDuration,
          hasAudio: false,
          frameSize: (width: 1440, height: 1080),
          codedFrameSize: (width: 1440, height: 1080),
        ),
        plan: _gpuPlan,
        hardware: _nvidia,
      );
      addTearDown(session.dispose);

      await session.start();

      expect(
        _argument(invocations.single, '-vf'),
        'setpts=PTS-STARTPTS+round(STARTPTS*TB*(60))/((60)*TB),fps=60,trim=start=0,'
        'scale_cuda=w=1440:h=1080:interp_algo=lanczos:format=nv12:reset_sar=1,'
        'pad_cuda=1920:1080:(ow-iw)/2:(oh-ih)/2:black,setsar=1',
      );
      expect(invocations.single, contains('-an'));
    },
  );

  test('rotated sources are scaled on the CPU before GPU encoding', () async {
    final invocations = <List<String>>[];
    final session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        invocations.add(arguments);
        _writeOutput(arguments, workingDirectory!);
        return _EncodeProcess()..finish();
      },
      video: const VideoInfo(
        path: 'sample.mp4',
        duration: _clipDuration,
        hasAudio: true,
        frameSize: (width: 1080, height: 1920),
        codedFrameSize: (width: 1920, height: 1080),
        rotation: 90,
      ),
      plan: _gpuPlan,
      hardware: _nvidia,
    );
    addTearDown(session.dispose);

    await session.start();

    final arguments = invocations.single;
    expect(_argument(arguments, '-hwaccel'), 'cuda');
    expect(arguments, isNot(contains('-hwaccel_output_format')));
    expect(_argument(arguments, '-vf'), contains('scale=w='));
    expect(_argument(arguments, '-pix_fmt'), 'nv12');
    expect(_argument(arguments, '-c:v'), 'hevc_nvenc');
  });

  test('oversized GPU exports retry in one pass at a lower bitrate', () async {
    final invocations = <List<String>>[];
    final progressEvents = <EncodeProgress>[];
    final session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        invocations.add(arguments);
        _writeOutput(
          arguments,
          workingDirectory!,
          oversized: invocations.length == 1,
        );
        return _EncodeProcess(
          progress: 'out_time_us=5000000\nprogress=continue\n',
        )..finish();
      },
      video: _gpuVideo,
      plan: _gpuPlan,
      hardware: _nvidia,
    );
    addTearDown(session.dispose);
    session.addListener(() {
      if (session.progress case final progress?) progressEvents.add(progress);
    });

    await session.start();

    expect(session.status, ExportStatus.succeeded);
    expect(invocations, hasLength(2));
    expect(
      invocations.map((arguments) => _argument(arguments, '-c:v')),
      everyElement('hevc_nvenc'),
    );
    final retryBitRate = int.parse(_argument(invocations.last, '-b:v'));
    expect(retryBitRate, lessThan(_gpuPlan.videoBitRate));
    expect(
      progressEvents
          .where((event) => event.fraction == 0.5)
          .map((event) => (event.attempt, event.pass, event.passCount)),
      [(1, 1, 1), (2, 1, 1)],
    );
  });

  test('export recovers only abandoned jobs on the working volume', () async {
    final scratch = await outputDirectory.createTemp('scratch-');
    final destination = await outputDirectory.createTemp('destination-');
    Future<Directory> previousJob({
      bool recent = false,
      bool owned = true,
      String candidate = ExportWorkspace.candidateName,
    }) async {
      final folder = await scratch.createTemp('.pam-punk-studio-encode-');
      final name = folder.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      final owner = await File.fromUri(
        folder.uri.resolve('.owner'),
      ).writeAsString(owned ? 'Pam Punk Studio export v1\n$name' : 'foreign');
      if (!recent) {
        await owner.setLastModified(
          DateTime.now().subtract(const Duration(days: 2)),
        );
      }
      final work = await Directory.fromUri(folder.uri.resolve('work/'))
          .create();
      await File.fromUri(work.uri.resolve('pamloop-2.yuv')).create();
      await File.fromUri(folder.uri.resolve(candidate)).create();
      return folder;
    }

    final abandoned = await previousJob();
    final legacy = await previousJob(candidate: 'candidate.mp4');
    final recent = await previousJob(recent: true);
    final foreign = await previousJob(owned: false);
    final active = await previousJob();
    final lease = await File.fromUri(active.uri.resolve('.owner'))
        .open(mode: FileMode.append);
    await lease.lock(FileLock.exclusive);
    addTearDown(lease.close);
    final modified = await previousJob();
    final unrelated = await File.fromUri(modified.uri.resolve('work/user.mp4'))
        .writeAsString('keep this');
    final engine = VideoEngine.withTools(
      ffmpeg: 'ffmpeg',
      ffprobe: 'ffprobe',
      hardware: _nvidia,
      workspaceRoot: scratch,
      startEncodeProcess: (_, arguments, {workingDirectory}) async {
        expect(Directory(workingDirectory!).parent.parent.path, scratch.path);
        expect(await destination.list().toList(), isEmpty);
        _writeOutput(arguments, workingDirectory);
        return _EncodeProcess()..finish();
      },
    );
    final session = ExportSession.forClip(
      engine: engine,
      video: _gpuVideo,
      start: Duration.zero,
      end: _clipDuration,
      plan: _gpuPlan,
      outputDirectory: destination,
    );
    addTearDown(session.dispose);
    await session.start();
    expect(session.error, isNull);
    expect(await session.output!.exists(), isTrue);
    expect(await abandoned.exists(), isFalse);
    expect(await legacy.exists(), isFalse);
    expect(await unrelated.readAsString(), 'keep this');
    expect(
      (await scratch.list().toList()).map((d) => d.path),
      unorderedEquals([recent.path, foreign.path, active.path, modified.path]),
    );
  }, skip: !Platform.isWindows);

  for (final capacityMiB in [512, 600]) {
    test(
      'a 3-second boomerang preflights just one copy at $capacityMiB MiB',
      () async {
        var launches = 0;
        final engine = VideoEngine.withTools(
          ffmpeg: 'ffmpeg',
          ffprobe: 'ffprobe',
          hardware: _nvidia,
          availableBytes: (_) => capacityMiB * 1024 * 1024,
          startEncodeProcess: (_, arguments, {workingDirectory}) async {
            launches++;
            _writeOutput(arguments, workingDirectory!);
            return _EncodeProcess()..finish();
          },
        );
        final session = ExportSession.forClip(
          engine: engine,
          video: _gpuVideo,
          start: Duration.zero,
          end: const Duration(seconds: 3),
          timing: TimePlan([
            for (var i = 0; i < 3; i++)
              TimePass(
                from: Duration.zero,
                to: const Duration(seconds: 3),
                start: Duration(seconds: i * 3),
                end: Duration(seconds: (i + 1) * 3),
                mode: i.isOdd ? PassMode.reverse : PassMode.forward,
              ),
          ]),
          plan: _gpuPlan,
          outputDirectory: outputDirectory,
        );
        addTearDown(session.dispose);
        await session.start();
        // 180 packed YUV420 frames use 559,872,000 bytes at 1920 × 1080.
        if (capacityMiB == 512) {
          expect(launches, 0);
          expect(session.status, ExportStatus.failed);
          expect(
            (session.error as ExportSpaceFailure).requiredBytes,
            greaterThanOrEqualTo(559872000),
          );
          expect(await outputDirectory.list().toList(), isEmpty);
        } else {
          expect(launches, 1);
          expect(session.status, ExportStatus.succeeded);
        }
      },
    );
  }

  ExportSession slowMotionSession(
    FrameInterpolation mode,
    EncodeProcessStarter startProcess, {
    ExportPlan plan = _gpuPlan,
    double speed = .25,
  }) {
    const input = Duration(seconds: 1);
    final session = ExportSession.forClip(
      engine: VideoEngine.withTools(
        ffmpeg: 'ffmpeg',
        ffprobe: 'ffprobe',
        hardware: _nvidia,
        startEncodeProcess: startProcess,
      ),
      video: _gpuVideo,
      start: Duration.zero,
      end: input,
      timing: TimePlan([
        TimePass(
          from: Duration.zero,
          to: input,
          start: Duration.zero,
          end: input * (1 / speed),
          initial: speed,
          finalRate: speed,
        ),
      ]),
      interpolation: mode,
      plan: plan,
      outputDirectory: outputDirectory,
    );
    addTearDown(session.dispose);
    return session;
  }

  Future<String> readGraph(List<String> arguments, String work) {
    final path = _argument(arguments, '-/filter_complex');
    return File.fromUri(Directory(work).uri.resolve(path)).readAsString();
  }

  for (final (mode, preset) in [
    (FrameInterpolation.rifeBalanced, 'balanced'),
    (FrameInterpolation.rifeMaxQuality, 'max_quality'),
  ]) {
    for (final message in [
      '[Parsed_pamrife_1] PAM_RIFE_ERROR: no Vulkan device',
      "[AVFilterGraph] No such filter: 'pamrife'",
      "Error applying option 'preset' to filter 'pamrife': Option not found",
    ]) {
      test('$mode reports $message without silently retrying', () async {
        final graphs = <String>[];
        final session = slowMotionSession(mode, (
          _,
          arguments, {
          workingDirectory,
        }) async {
          graphs.add(await readGraph(arguments, workingDirectory!));
          return _EncodeProcess(diagnostics: message)..finish(1);
        });
        await session.start();
        expect(
          graphs.single,
          contains(
            'pamrife=input_frames=60:output_frames=240:fps=60:preset=$preset',
          ),
        );
        expect(session.status, ExportStatus.failed);
        final error = session.error as VideoEncodingFailure;
        expect(error.issue, ExportIssue.rife);
        expect(
          localizedFailure(error, AppLocalizationsEn()),
          contains('No frame generation'),
        );
        expect(await outputDirectory.list().toList(), isEmpty);
      });
    }

    test('$mode survives a switch from NVENC to x265', () async {
      final encoders = <String>[];
      final session = slowMotionSession(mode, (
        _,
        arguments, {
        workingDirectory,
      }) async {
        final graph = await readGraph(arguments, workingDirectory!);
        expect(
          graph,
          contains(
            'pamrife=input_frames=60:output_frames=240:fps=60:preset=$preset',
          ),
        );
        final encoder = _argument(arguments, '-c:v');
        encoders.add(encoder);
        if (encoder == 'hevc_nvenc') {
          return _EncodeProcess(diagnostics: 'No capable devices found')
            ..finish(1);
        }
        _writeOutput(arguments, workingDirectory);
        return _EncodeProcess()..finish();
      });
      await session.start();
      expect(session.status, ExportStatus.succeeded);
      expect(encoders.first, 'hevc_nvenc');
      expect(encoders.last, 'libx265');
    });
  }

  test(
    'a saved RIFE preset is skipped when half speed already supplies 30 fps',
    () async {
      final session = slowMotionSession(
        FrameInterpolation.rifeMaxQuality,
        (_, arguments, {workingDirectory}) async {
          final graph = await readGraph(arguments, workingDirectory!);
          expect(graph, isNot(contains('pamrife')));
          _writeOutput(arguments, workingDirectory);
          return _EncodeProcess()..finish();
        },
        plan: _plan,
        speed: .5,
      );
      await session.start();
      expect(session.status, ExportStatus.succeeded);
    },
  );

  test('a full disk stops the first encode even with a GPU fallback', () async {
    var launches = 0;
    final session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        launches++;
        _writeOutput(arguments, workingDirectory!);
        return _EncodeProcess(
          diagnostics:
              'Error writing trailer: No space left on device\n'
              '${'Finishing remaining frames\n' * 45}',
        )..finish(1);
      },
      video: _gpuVideo,
      plan: _gpuPlan,
      hardware: _nvidia,
    );
    addTearDown(session.dispose);
    await session.start();
    expect(session.status, ExportStatus.failed);
    expect(launches, 1);
    final error = session.error as VideoEncodingFailure;
    expect(error.issue, ExportIssue.diskFull);
    expect(error.diagnostics, contains('No space left on device'));
    expect(error.diagnostics.split('\n').length, lessThanOrEqualTo(40));
    expect(await outputDirectory.list().toList(), isEmpty);
  });

  for (final message in [
    'Error opening output file candidate.mp4: Permission denied',
    'Error opening input: No such file or directory',
    'Error opening input: Invalid data found when processing input',
    "[AVFilterGraph] No such filter: 'pamloop'",
    'Error parsing filterchain: Invalid argument',
    '[Parsed_pamfx_11] Malformed effects.bin (expected sorted PFX1 records).',
    '[out#0/mp4] Error writing trailer: Input/output error',
    '[fc#0] Error while filtering: Input/output error',
    'Stream specifier 2:v in filtergraph description matches no streams.',
  ]) {
    test('a deterministic failure disables all retries for $message', () async {
      var launches = 0;
      final session = _session(
        outputDirectory,
        (_, arguments, {workingDirectory}) async {
          launches++;
          return _EncodeProcess(diagnostics: message)..finish(1);
        },
        video: _gpuVideo,
        plan: _gpuPlan,
        hardware: _nvidia,
      );
      addTearDown(session.dispose);
      await session.start();
      expect(session.status, ExportStatus.failed);
      expect(launches, 1);
      expect((session.error as VideoEncodingFailure).diagnostics, message);
      expect(await outputDirectory.list().toList(), isEmpty);
    });
  }

  test('a missing CUDA scaler can still fall back to CPU filters', () async {
    var launches = 0;
    final session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        launches++;
        if (arguments.contains('-hwaccel_output_format')) {
          return _EncodeProcess(
            diagnostics: "No such filter: 'scale_cuda'\nError initializing complex filters.",
          )..finish(1);
        }
        _writeOutput(arguments, workingDirectory!);
        return _EncodeProcess()..finish();
      },
      video: _gpuVideo,
      plan: _gpuPlan,
      hardware: _nvidia,
    );
    addTearDown(session.dispose);
    await session.start();
    expect(session.status, ExportStatus.succeeded);
    expect(launches, 2);
  });

  test('a failing GPU encoder falls back to x265', () async {
    final invocations = <List<String>>[];
    final progressEvents = <EncodeProgress>[];
    final session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        invocations.add(arguments);
        if (arguments.contains('hevc_nvenc')) {
          return _EncodeProcess(diagnostics: 'No capable devices found\n')
            ..finish(1);
        }
        _writeOutput(arguments, workingDirectory!);
        return _EncodeProcess(
          progress: 'out_time_us=5000000\nprogress=continue\n',
        )..finish();
      },
      video: _gpuVideo,
      plan: _gpuPlan,
      hardware: _nvidia,
    );
    addTearDown(session.dispose);
    session.addListener(() {
      if (session.progress case final progress?) progressEvents.add(progress);
    });

    await session.start();

    expect(session.status, ExportStatus.succeeded);
    expect(invocations.map((arguments) => _argument(arguments, '-c:v')), [
      'hevc_nvenc',
      'hevc_nvenc',
      'hevc_nvenc',
      'libx265',
      'libx265',
    ]);
    // Each GPU attempt drops one hardware dependency before x265 takes over.
    expect(invocations[0], contains('-hwaccel_output_format'));
    expect(invocations[1], isNot(contains('-hwaccel_output_format')));
    expect(invocations[1], contains('-hwaccel'));
    expect(invocations[2], isNot(contains('-hwaccel')));
    expect(
      invocations
          .skip(3)
          .map((arguments) => _argument(arguments, '-x265-params')),
      [
        'pass=1:stats=x265-pass.log:slow-firstpass=0:high-tier=0',
        'pass=2:stats=x265-pass.log:high-tier=0',
      ],
    );
    expect(invocations[3], contains('-hwaccel'));
    expect(progressEvents.last.plan?.encoder, HevcEncoder.x265);
    expect(session.progress?.attempt, 1);
    expect(session.frameAttempt, 2);
    expect(await session.output!.readAsString(), 'final encode');
  });

  test('GPU plans use x265 when no hardware encoder is available', () async {
    final invocations = <List<String>>[];
    final session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        invocations.add(arguments);
        _writeOutput(arguments, workingDirectory!);
        return _EncodeProcess()..finish();
      },
      video: _gpuVideo,
      plan: _gpuPlan,
    );
    addTearDown(session.dispose);

    await session.start();

    expect(session.status, ExportStatus.succeeded);
    expect(
      invocations.map((arguments) => _argument(arguments, '-c:v')),
      everyElement('libx265'),
    );
    expect(invocations.first, isNot(contains('-hwaccel')));
  });

  test('GPU plans use the detected hardware encoder', () async {
    for (final (hardware, level) in [
      (
        const HardwareSupport(
          encoder: HevcEncoder.qsv,
          decoder: HardwareDecoder.d3d11va,
        ),
        '41',
      ),
      (
        const HardwareSupport(
          encoder: HevcEncoder.amf,
          decoder: HardwareDecoder.d3d11va,
        ),
        '123',
      ),
    ]) {
      final invocations = <List<String>>[];
      final session = _session(
        outputDirectory,
        (_, arguments, {workingDirectory}) async {
          invocations.add(arguments);
          _writeOutput(arguments, workingDirectory!);
          return _EncodeProcess()..finish();
        },
        video: _gpuVideo,
        plan: _gpuPlan,
        hardware: hardware,
      );
      addTearDown(session.dispose);

      await session.start();

      final arguments = invocations.single;
      expect(_argument(arguments, '-c:v'), hardware.encoder!.codec);
      expect(_argument(arguments, '-hwaccel'), 'd3d11va');
      expect(arguments, isNot(contains('-hwaccel_output_format')));
      expect(_argument(arguments, '-pix_fmt'), 'nv12');
      // Each encoder spells the Main tier Level 4.1 differently.
      expect(_argument(arguments, '-level:v'), level);
      expect(
        _argument(
          arguments,
          hardware.encoder == HevcEncoder.amf ? '-profile_tier:v' : '-tier:v',
        ),
        'main',
      );
      if (hardware.encoder == HevcEncoder.qsv) {
        expect(_argument(arguments, '-low_power'), '1');
        expect(_argument(arguments, '-extbrc'), '1');
      }
      expect(arguments, isNot(contains('-look_ahead_depth')));
      expect(arguments, isNot(contains('-tf_level')));
      for (final file in outputDirectory.listSync()) {
        file.deleteSync(recursive: true);
      }
    }
  });

  test('encoders use the option set that passed their test encode', () async {
    Future<List<String>> exportWith(HardwareSupport hardware) async {
      final invocations = <List<String>>[];
      final session = _session(
        outputDirectory,
        (_, arguments, {workingDirectory}) async {
          invocations.add(arguments);
          _writeOutput(arguments, workingDirectory!);
          return _EncodeProcess()..finish();
        },
        video: _gpuVideo,
        plan: _gpuPlan,
        hardware: hardware,
      );
      addTearDown(session.dispose);
      await session.start();
      for (final file in outputDirectory.listSync()) {
        file.deleteSync(recursive: true);
      }
      return invocations.single;
    }

    // Without the lookahead level and the temporal filter.
    final reduced = await exportWith(
      const HardwareSupport(
        encoder: HevcEncoder.nvenc,
        decoder: HardwareDecoder.cuda,
        features: EncoderFeatures.reduced,
      ),
    );
    expect(_argument(reduced, '-bf'), '4');
    expect(_argument(reduced, '-temporal-aq'), '1');
    expect(reduced, isNot(contains('-lookahead_level')));
    expect(reduced, isNot(contains('-tf_level')));

    // Also without B-frames and temporal AQ.
    final basic = await exportWith(
      const HardwareSupport(
        encoder: HevcEncoder.nvenc,
        decoder: HardwareDecoder.cuda,
        features: EncoderFeatures.basic,
      ),
    );
    expect(_argument(basic, '-bf'), '0');
    expect(_argument(basic, '-b_ref_mode'), 'disabled');
    expect(_argument(basic, '-temporal-aq'), '0');
    expect(basic, isNot(contains('-tf_level')));

    // Quick Sync on its full-power encoder.
    final fullPower = await exportWith(
      const HardwareSupport(
        encoder: HevcEncoder.qsv,
        decoder: HardwareDecoder.d3d11va,
        features: EncoderFeatures.reduced,
      ),
    );
    expect(_argument(fullPower, '-c:v'), 'hevc_qsv');
    expect(fullPower, isNot(contains('-low_power')));
  });

  test('GPU size retries lower the rate the encoder received', () async {
    final invocations = <List<String>>[];
    final session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        invocations.add(arguments);
        _writeOutput(
          arguments,
          workingDirectory!,
          oversized: invocations.length == 1,
        );
        return _EncodeProcess()..finish();
      },
      video: _gpuVideo,
      plan: const ExportPlan(
        width: 1920,
        height: 1080,
        frameRate: 60,
        videoBitRate: 35000000,
        audioBitRate: 128000,
        encoder: HevcEncoder.nvenc,
      ),
      hardware: _nvidia,
    );
    addTearDown(session.dispose);

    await session.start();

    // The first attempt is capped at 30 Mb/s, so the retry must go below it.
    expect(_argument(invocations.first, '-b:v'), '30000000');
    expect(int.parse(_argument(invocations.last, '-b:v')), lessThan(30000000));
  });

  test(
    'GPU exports that miss the budget at the minimum rate use x265',
    () async {
      final invocations = <List<String>>[];
      final session = _session(
        outputDirectory,
        (_, arguments, {workingDirectory}) async {
          invocations.add(arguments);
          // GPU rate control cannot reach the tiny budget of a long clip.
          _writeOutput(
            arguments,
            workingDirectory!,
            bytes: arguments.contains('hevc_nvenc') ? 40000000 : null,
          );
          return _EncodeProcess()..finish();
        },
        video: _gpuVideo,
        plan: const ExportPlan(
          width: 1280,
          height: 720,
          frameRate: 60,
          videoBitRate: 20000,
          audioBitRate: 128000,
          encoder: HevcEncoder.nvenc,
        ),
        hardware: _nvidia,
      );
      addTearDown(session.dispose);

      await session.start();

      expect(session.status, ExportStatus.succeeded);
      expect(invocations.map((arguments) => _argument(arguments, '-c:v')), [
        'hevc_nvenc',
        'libx265',
        'libx265',
      ]);
      expect(await session.output!.readAsString(), 'final encode');
    },
  );

  test('cancelling during a failing GPU attempt does not start x265', () async {
    final invocations = <List<String>>[];
    late final ExportSession session;
    session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        invocations.add(arguments);
        unawaited(session.cancel());
        return _EncodeProcess(diagnostics: 'encoder stopped\n')..finish(1);
      },
      video: _gpuVideo,
      plan: _gpuPlan,
      hardware: _nvidia,
    );
    addTearDown(session.dispose);

    await session.start();

    expect(session.status, ExportStatus.cancelled);
    expect(invocations.map((arguments) => _argument(arguments, '-c:v')), [
      'hevc_nvenc',
    ]);
    expect(await outputDirectory.list().toList(), isEmpty);
  });

  test('a decoder failure during a pass-two retry reruns pass one', () async {
    final invocations = <List<String>>[];
    final session = _session(
      outputDirectory,
      (_, arguments, {workingDirectory}) async {
        invocations.add(arguments);
        if (invocations.length == 3) {
          return _EncodeProcess(
            progress: 'out_time_us=5000000\nprogress=continue\n',
            diagnostics: 'decoder lost\n',
          )..finish(1);
        }
        _writeOutput(
          arguments,
          workingDirectory!,
          oversized: invocations.length == 2,
        );
        return _EncodeProcess()..finish();
      },
      plan: const ExportPlan(
        width: 1280,
        height: 720,
        frameRate: 30,
        videoBitRate: 2000000,
        audioBitRate: 128000,
      ),
      hardware: _nvidia,
    );
    addTearDown(session.dispose);

    await session.start();

    expect(session.status, ExportStatus.succeeded);
    expect(session.frameAttempt, 3);
    String describe(List<String> arguments) =>
        '${arguments.contains('-hwaccel') ? 'gpu' : 'cpu'} '
        '${_argument(arguments, '-x265-params').split(':').first}';
    // Statistics from the hardware decoder are not reused after switching
    // to the software decoder.
    expect(invocations.map(describe), [
      'gpu pass=1',
      'gpu pass=2',
      'gpu pass=2',
      'cpu pass=1',
      'cpu pass=2',
    ]);
  });

  test('cancelling while finishing never publishes the candidate', () async {
    late Directory work;
    final destination = File.fromUri(
      outputDirectory.uri.resolve('sample - 0-10000.mp4'),
    );
    final stages = <EncodeStage>[];
    final session = _session(outputDirectory, (
      _,
      args, {
      workingDirectory,
    }) async {
      work = Directory(workingDirectory!);
      _writeOutput(args, workingDirectory);
      return _EncodeProcess()..finish();
    });
    addTearDown(session.dispose);
    session.addListener(() {
      if (session.status != ExportStatus.running) return;
      stages.add(session.stage);
      if (session.stage == EncodeStage.finalizing) unawaited(session.cancel());
    });
    await session.start();
    expect(
      stages,
      containsAllInOrder([
        EncodeStage.preparing,
        EncodeStage.detectingHardware,
        EncodeStage.checkingStorage,
        EncodeStage.encoding,
        EncodeStage.finalizing,
      ]),
    );
    expect(session.status, ExportStatus.cancelled);
    expect(await work.exists(), isFalse);
    expect(await destination.exists(), isFalse);
    expect(await outputDirectory.list().toList(), isEmpty);
  });

  test('a file created during encoding wins the publication race', () async {
    final destination = File.fromUri(
      outputDirectory.uri.resolve('sample - 0-10000.mp4'),
    );
    final session = _session(outputDirectory, (
      _,
      args, {
      workingDirectory,
    }) async {
      _writeOutput(args, workingDirectory!);
      await destination.writeAsString('other application');
      return _EncodeProcess()..finish();
    });
    addTearDown(session.dispose);
    await session.start();
    expect(session.status, ExportStatus.failed);
    expect(session.error, VideoFailure.outputAlreadyExists);
    expect(await destination.readAsString(), 'other application');
    expect(await outputDirectory.list().toList(), hasLength(1));
  });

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
  VideoInfo video = _video,
  Duration start = Duration.zero,
  ExportPlan plan = _plan,
  HardwareSupport hardware = HardwareSupport.none,
}) => ExportSession.forClip(
  engine: VideoEngine.withTools(
    ffmpeg: 'ffmpeg',
    ffprobe: 'ffprobe',
    startEncodeProcess: startProcess,
    hardware: hardware,
  ),
  video: video,
  start: start,
  end: _clipDuration,
  plan: plan,
  outputDirectory: outputDirectory,
  prepare: prepare,
);

/// Simulates FFmpeg output for both file and statistics passes.
void _writeOutput(
  List<String> arguments,
  String workingDirectory, {
  bool oversized = false,
  int? bytes,
}) {
  final work = Directory(workingDirectory);
  if (arguments[arguments.length - 2] == 'null') {
    File.fromUri(work.uri.resolve('x265-pass.log'))
        .writeAsStringSync('encoder statistics');
    return;
  }
  final candidate = File.fromUri(work.uri.resolve(arguments.last));
  final size =
      bytes ?? (oversized ? DiscordUploadLimit.mb20.bytes + 4096 : null);
  if (size == null) {
    candidate.writeAsStringSync('final encode');
    return;
  }
  final file = candidate.openSync(mode: FileMode.write);
  try {
    file.truncateSync(size);
  } finally {
    file.closeSync();
  }
}

String _argument(List<String> arguments, String option) =>
    arguments[arguments.indexOf(option) + 1];

/// The encoder already moved the MP4 into place and is cleaning up.
final class _FinalizingTask implements EncodeTask {
  _FinalizingTask(this.result);

  @override
  final Future<File> result;

  @override
  void cancel() {}
}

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
