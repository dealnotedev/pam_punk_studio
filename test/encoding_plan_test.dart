import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  test('local audio needs a nonempty cut and has no upload size limit', () {
    const longCut = Duration(hours: 8);
    for (final format in AudioFormat.values) {
      ExportPlan? plan(Duration duration) => ExportPlan.forAudio(
        format: format,
        duration: duration,
        hasAudio: true,
      );
      expect(plan(Duration.zero), isNull);
      final audio = plan(longCut)!;
      expect(audio.isAudioOnly, isTrue);
      expect(audio.canSendToPhone, isFalse);
      expect(audio.extension, format.name);
      expect(audio.fitsSize(0), isFalse);
      expect(audio.fitsSize(5 << 30), isTrue);
      expect(audio.retryForSize(5 << 30, longCut), isNull);
      expect(audio.withEncoder(HevcEncoder.nvenc), same(audio));
    }
  });

  group('Discord upload limit', () {
    for (final limit in DiscordUploadLimit.values) {
      test('${limit.label} scales the budget and survives retries', () {
        // Proportional durations give the same video budget at every size.
        final duration = Duration(seconds: limit.megabytes * 3);
        final plan = ExportPlan.forClip(
          duration: duration,
          frameSize: (width: 1920, height: 1080),
          frameRate: 60,
          hasAudio: true,
          discordUploadLimit: limit,
        )!;
        expect(plan.videoBitRate, 2381333);
        expect(plan.crf, isNull);
        final gpu = plan.withEncoder(HevcEncoder.nvenc);
        final retry = gpu.retryForSize(limit.bytes, duration)!;
        expect(
          retry.videoBitRate,
          inExclusiveRange(2200000, plan.videoBitRate),
        );
        for (final next in [
          plan,
          gpu,
          retry,
          retry.withEncoder(HevcEncoder.x265),
        ]) {
          expect(next.discordUploadLimit, limit);
          expect(next.sizeLimitBytes, limit.bytes);
          expect(next.fitsSize(limit.bytes - 1), isTrue);
          expect(next.fitsSize(limit.bytes), isFalse);
          expect(next.fitsSize(limit.bytes + 1), isFalse);
        }
      });
    }

    test('the largest limit still respects Main tier on short trims', () {
      const duration = Duration(seconds: 3);
      final plan = ExportPlan.forClip(
        duration: duration,
        hasAudio: true,
        discordUploadLimit: DiscordUploadLimit.gb1,
      )!;
      expect(plan.sizeLimitBytes, 1000000000);
      expect(
        plan.qualityRateControl(duration)!.maxBitRate,
        ExportPlan.maximumVideoBitRate,
      );
      final retry = plan.retryForSize(plan.sizeLimitBytes, duration)!;
      expect(retry.crf, isNull);
      expect(retry.videoBitRate, ExportPlan.maximumVideoBitRate);
      expect(retry.discordUploadLimit, DiscordUploadLimit.gb1);
    });
  });

  group('Send to Phone', () {
    const limit = 48 << 20;
    const target = limit * 95 ~/ 100;
    const hd = (width: 1920, height: 1080);

    test('budgets a local MP4 independently of Discord and TikTok', () {
      const duration = Duration(seconds: 60);
      final phone = ExportPlan.forPhone(
        duration: duration,
        frameSize: hd,
        frameRate: 60,
        hasAudio: true,
      )!;
      final discord = ExportPlan.forClip(duration: duration, hasAudio: true)!;
      final tiktok = ExportPlan.forTikTok(
        duration: duration,
        frameSize: hd,
        frameRate: 60,
        hasAudio: true,
      )!;
      expect(phone.destination, ExportProfile.phone);
      expect(phone.isTikTok, isFalse);
      expect(phone.sizeLimitBytes, limit);
      expect(phone.fitsSize(0), isFalse);
      expect(phone.fitsSize(20_000_000), isTrue);
      expect(phone.fitsSize(limit), isTrue);
      expect(phone.fitsSize(limit + 1), isFalse);
      expect(
        _estimatedBytes(phone, duration),
        inInclusiveRange(target - 8, target),
      );
      expect(phone.crf, isNull);
      expect(discord.isPhone, isFalse);
      expect(discord.fitsSize(19_999_999), isTrue);
      expect(discord.fitsSize(20_000_000), isFalse);
      expect(tiktok.isPhone, isFalse);
      expect(tiktok.fitsSize(4_000_000_000), isTrue);
      expect(tiktok.fitsSize(4_000_000_001), isFalse);
    });

    test('drops resolution before halving 60 fps on a tight budget', () {
      for (final (seconds, width, height, fps) in [
        (74, 1920, 1080, 60),
        (75, 1280, 720, 60),
        (161, 1280, 720, 60),
        (162, 1280, 720, 30),
      ]) {
        final phone = ExportPlan.forPhone(
          duration: Duration(seconds: seconds),
          frameSize: hd,
          frameRate: 60,
          hasAudio: true,
        )!;
        expect(
          (phone.width, phone.height, phone.frameRate),
          (width, height, fps),
        );
        expect(phone.audioBitRate, 128000);
      }
    });

    test('preserves orientation, shape and fractional frame rates', () {
      for (final (frame, seconds, size, fps) in [
        ((width: 2160, height: 3840), 6, (1080, 1920), '60000/1001'),
        ((width: 3840, height: 2160), 210, (1280, 720), '30000/1001'),
        ((width: 2560, height: 1080), 6, (1920, 810), '60000/1001'),
        ((width: 640, height: 360), 6, (640, 360), '60000/1001'),
        ((width: 641, height: 359), 6, (640, 358), '60000/1001'),
      ]) {
        final phone = ExportPlan.forPhone(
          duration: Duration(seconds: seconds),
          frameSize: frame,
          frameRate: 120000 / 1001,
          hasAudio: false,
        )!;
        expect((phone.width, phone.height), size);
        expect(phone.frameRateArgument, fps);
        expect(phone.audioBitRate, 0);
      }
      expect(
        ExportPlan.forPhone(
          duration: const Duration(seconds: 2),
          hasAudio: false,
          crop: VideoCrop.vertical,
        ),
        isNull,
      );
    });

    test('uses edited duration, display dimensions and audible layers', () {
      const source = VideoInfo(
        path: 'rotated.mp4',
        duration: Duration(minutes: 30),
        hasAudio: true,
        rotation: 90,
        frameSize: (width: 2160, height: 3840),
        codedFrameSize: (width: 3840, height: 2160),
        averageFrameRate: 120,
      );
      const editedDuration = Duration(seconds: 15);
      for (final (muted, added, bitrate) in [
        (true, false, 0),
        (false, false, 128000),
        (true, true, 128000),
      ]) {
        final phone = VideoEngine.planPhoneExport(
          source,
          editedDuration,
          sourceMuted: muted,
          addedSound: added,
        )!;
        expect((phone.width, phone.height, phone.frameRate), (1080, 1920, 60));
        expect(phone.audioBitRate, bitrate);
        expect(
          _estimatedBytes(phone, editedDuration),
          inInclusiveRange(target - 2, target),
        );
      }
    });

    test('keeps the crop and limit through encoder and bitrate changes', () {
      const duration = Duration(seconds: 12);
      final crop = VideoCrop.vertical.positioned(.9, .25);
      final original = ExportPlan.forPhone(
        duration: duration,
        frameSize: (width: 3840, height: 2160),
        frameRate: 60,
        hasAudio: true,
        crop: crop,
      )!;
      expect(original.crf, 18);
      for (final encoder in HevcEncoder.values) {
        final changed = original.withEncoder(encoder);
        final retry = changed.retryForSize(limit + 1, duration)!;
        final next = retry.retryForSize(limit + 1, duration)!;
        for (final plan in [
          changed,
          retry,
          next,
          changed.withEncoder(HevcEncoder.x265),
        ]) {
          expect(plan.isPhone, isTrue);
          expect(plan.sizeLimitBytes, limit);
          expect(plan.crop, crop);
          expect((plan.width, plan.height, plan.frameRate), (1080, 1920, 60));
          expect(plan.audioBitRate, 128000);
        }
        expect(retry.encoder, encoder);
        expect(retry.crf, isNull);
        expect(next.videoBitRate, lessThan(retry.videoBitRate));
        expect(
          _estimatedBytes(next, duration),
          inExclusiveRange(40_000_000, target),
        );
        if (encoder.isHardware) {
          expect(
            retry.hardwareRateControl.targetBitRate,
            lessThan(changed.hardwareRateControl.targetBitRate),
          );
        }
      }
    });

    test('short trims keep Main tier rate control on each pass', () {
      const duration = Duration(milliseconds: 1);
      final phone = ExportPlan.forPhone(duration: duration, hasAudio: true)!;
      final rates = phone.qualityRateControl(duration)!;
      expect(rates.maxBitRate, ExportPlan.maximumVideoBitRate);
      expect(rates.bufferBits, lessThanOrEqualTo(rates.maxBitRate));
      final retry = phone.retryForSize(limit + 1, duration)!;
      expect(retry.videoBitRate, ExportPlan.maximumVideoBitRate);
      expect(retry.crf, isNull);
      final gpu = phone.withEncoder(HevcEncoder.nvenc).hardwareRateControl;
      expect(gpu.maxBitRate, ExportPlan.maximumVideoBitRate);
      expect(gpu.targetBitRate, 30_000_000);
    });

    test(
      'reserves muxing and minimum rates right up to the duration limit',
      () {
        for (final audio in [true, false]) {
          final rate =
              ExportPlan.minimumVideoBitRate +
              ExportPlan.containerBitRate +
              (audio ? 24000 : 0);
          final longest = Duration(microseconds: target * 8000000 ~/ rate);
          ExportPlan? plan(Duration duration) =>
              ExportPlan.forPhone(duration: duration, hasAudio: audio);
          final phone = plan(longest)!;
          expect(phone.videoBitRate, ExportPlan.minimumVideoBitRate);
          expect(phone.audioBitRate, audio ? 24000 : 0);
          expect(phone.retryForSize(limit + 1, longest), isNull);
          expect(plan(longest + const Duration(microseconds: 1)), isNull);
          expect(plan(Duration.zero), isNull);
        }
      },
    );
  });

  test('a crop pans on the excess axis and centers the rounding margin', () {
    const uhd = (width: 3840, height: 2160);
    const vertical = VideoCrop.vertical;
    expect(vertical.origin(uhd), (x: 1317, y: 8));
    final corner = vertical.positioned(2, -.5);
    expect(corner.origin(uhd), (x: 2634, y: 8));
    expect((corner.x, corner.y), (1, 0));
    expect(corner.aspectRatioLabel, '9:16');
    expect(corner, isNot(vertical));
    expect(corner.positioned(.5, .5), vertical);
    // 608:1080 is wider than 9:16 even though rounding leaves more
    // spare pixels vertically than horizontally.
    expect(corner.origin((width: 608, height: 1080)), (x: 14, y: 12));
    expect({corner, vertical.positioned(1, 0)}, hasLength(1));
    expect(VideoCrop.square.origin((width: 641, height: 360)), (x: 141, y: 0));
    const portrait = (width: 2160, height: 3840);
    final wide = VideoCrop.wide.positioned(.25, .75);
    expect(wide.sourceSize(portrait), (width: 2144, height: 1206));
    expect(wide.origin(portrait), (x: 8, y: 1976));
    // Matching ratios leave only the margin of the even-sized crop.
    expect(wide.origin((width: 1904, height: 1071)), (x: 8, y: 5));
    expect(wide.aspectRatioLabel, '16:9');
    expect(wide.outputSize((width: 7680, height: 4320)), (
      width: 1920,
      height: 1080,
    ));
    expect(wide.outputSize((width: 360, height: 640)), (
      width: 640,
      height: 360,
    ));
  });

  test(
    'Discord plans preserve the crop through budget and encoder changes',
    () {
      final crop = VideoCrop.vertical.positioned(.9, .25);
      for (final seconds in [4, 120]) {
        final duration = Duration(seconds: seconds);
        final plan = ExportPlan.forClip(
          duration: duration,
          frameSize: (width: 3840, height: 2160),
          frameRate: 60,
          hasAudio: true,
          crop: crop,
        )!;
        for (final encoder in HevcEncoder.values) {
          final changed = plan.withEncoder(encoder);
          final retried = changed.retryForSize(24000000, duration)!;
          for (final next in [plan, changed, retried]) {
            expect(next.crop, crop);
            expect((
              next.width,
              next.height,
            ), seconds == 4 ? (1080, 1920) : (720, 1280));
            expect(next.isTikTok, isFalse);
          }
        }
      }
      for (final frame in [null, (width: 12, height: 12)]) {
        expect(
          ExportPlan.forClip(
            duration: const Duration(seconds: 1),
            frameSize: frame,
            hasAudio: false,
            crop: crop,
          ),
          isNull,
        );
      }
    },
  );

  test('a short high-resolution selection uses quality mode first', () {
    const duration = Duration(seconds: 4);
    final plan = ExportPlan.forClip(
      duration: duration,
      frameSize: (width: 3840, height: 2160),
      frameRate: 120,
      sourceBitRate: 70000000,
      hasAudio: true,
    )!;

    expect((plan.width, plan.height), (1920, 1080));
    expect(plan.frameRate, 60);
    expect(plan.crf, 18);
    expect(_estimatedBytes(plan, duration), 19000000);
  });

  test('quality rate control reserves space for the encoder buffer', () {
    const duration = Duration(seconds: 6);
    final plan = ExportPlan.forClip(
      duration: duration,
      frameSize: (width: 3840, height: 2160),
      frameRate: 60,
      sourceBitRate: 70000000,
      hasAudio: true,
    )!;

    expect(plan.videoBitRate, 25181333);
    expect(plan.qualityRateControl(duration), (
      crf: 18,
      maxBitRate: 23244307,
      bufferBits: 11622153,
    ));
  });

  test('quality limits fit FFmpeg options even for very short trims', () {
    for (final duration in [
      const Duration(milliseconds: 1),
      const Duration(milliseconds: 100),
    ]) {
      final plan = ExportPlan.forClip(duration: duration, hasAudio: true)!;
      final limits = plan.qualityRateControl(duration)!;

      expect(
        limits.maxBitRate,
        inInclusiveRange(1000, ExportPlan.maximumVideoBitRate),
      );
      expect(limits.bufferBits, inInclusiveRange(1000, 0x7fffffff));
      expect(
        limits.maxBitRate * duration.inMicroseconds ~/ 1000000 +
            limits.bufferBits,
        lessThanOrEqualTo(
          plan.videoBitRate * duration.inMicroseconds ~/ 1000000,
        ),
      );
    }
  });

  test('Discord lowers resolution before halving the frame rate', () {
    for (final (seconds, width, height, fps) in [
      (29, 1920, 1080, 60),
      (30, 1280, 720, 60),
      (64, 1280, 720, 60),
      (65, 1280, 720, 30),
    ]) {
      final plan = ExportPlan.forClip(
        duration: Duration(seconds: seconds),
        frameSize: (width: 1920, height: 1080),
        frameRate: 60,
        hasAudio: true,
      )!;

      expect((plan.width, plan.height, plan.frameRate), (width, height, fps));
    }
  });

  test('a high source bitrate can move the switch to 30 fps earlier', () {
    const duration = Duration(minutes: 1);
    final plan = ExportPlan.forClip(
      duration: duration,
      frameSize: (width: 1920, height: 1080),
      frameRate: 60,
      sourceBitRate: 16000000,
      hasAudio: true,
    )!;

    expect((plan.width, plan.height), (1280, 720));
    expect(plan.frameRate, 30);
    expect(plan.crf, isNull);
    expect(plan.qualityRateControl(duration), isNull);
    expect(plan.audioBitRate, 128000);
    expect(_estimatedBytes(plan, duration), 18999997.5);
  });

  test('a 720p source still drops from 60 fps on a tight budget', () {
    final plan = ExportPlan.forClip(
      duration: const Duration(seconds: 70),
      frameSize: (width: 1280, height: 720),
      frameRate: 60,
      hasAudio: true,
    )!;

    expect((plan.width, plan.height, plan.frameRate), (1280, 720, 30));
  });

  test('a tight budget halves only the 60 fps rates without cadence drift', () {
    for (final (sourceFps, outputFps) in [
      (59.99977, '30'),
      (60000 / 1001, '30000/1001'),
      (120000 / 1001, '30000/1001'),
      (120.0, '30'),
      (50.0, '50'),
      (48.0, '48'),
      (30.0, '30'),
      (25.0, '25'),
      (24000 / 1001, '24000/1001'),
    ]) {
      final plan = ExportPlan.forClip(
        duration: const Duration(minutes: 2),
        frameSize: (width: 1920, height: 1080),
        frameRate: sourceFps,
        hasAudio: true,
      )!;

      expect(plan.frameRateArgument, outputFps);
    }
  });

  test('small sources keep their native rate and are not enlarged', () {
    final plan = ExportPlan.forClip(
      duration: const Duration(seconds: 10),
      frameSize: (width: 641, height: 359),
      frameRate: 24000 / 1001,
      sourceBitRate: 1400000,
      hasAudio: false,
    )!;

    expect((plan.width, plan.height), (640, 358));
    expect(plan.frameRate, 24000 / 1001);
    expect(plan.audioBitRate, 0);
    expect(plan.crf, 18);
  });

  test('tiny sources meet the minimum HEVC frame dimensions', () {
    final plan = ExportPlan.forClip(
      duration: const Duration(seconds: 1),
      frameSize: (width: 8, height: 8),
      hasAudio: false,
    )!;

    expect((plan.width, plan.height), (16, 16));
  });

  test('portrait and ultrawide sources keep their orientation and aspect', () {
    final portrait = ExportPlan.forClip(
      duration: const Duration(seconds: 5),
      frameSize: (width: 1440, height: 2560),
      frameRate: 30,
      hasAudio: false,
    )!;
    final wide = ExportPlan.forClip(
      duration: const Duration(seconds: 5),
      frameSize: (width: 2560, height: 1080),
      frameRate: 30,
      hasAudio: false,
    )!;

    expect((portrait.width, portrait.height), (1080, 1920));
    expect((wide.width, wide.height), (1920, 810));
  });

  test('bits per pixel choose between quality and two-pass mode', () {
    ExportPlan planFor(Duration duration, {int? sourceBitRate}) =>
        ExportPlan.forClip(
          duration: duration,
          frameSize: (width: 1920, height: 1080),
          frameRate: 60,
          sourceBitRate: sourceBitRate,
          hasAudio: false,
        )!;

    final short = planFor(const Duration(seconds: 8));
    final long = planFor(const Duration(seconds: 20));
    expect(short.bitsPerPixel, greaterThanOrEqualTo(0.15));
    expect(short.crf, 18);
    expect(long.bitsPerPixel, lessThan(0.15));
    expect(long.crf, isNull);
    // A low source bitrate does not predict the trim's complexity.
    expect(
      planFor(const Duration(seconds: 20), sourceBitRate: 4000000).crf,
      isNull,
    );
  });

  test('hardware plans keep the frame and budget without CRF', () {
    const duration = Duration(seconds: 4);
    ExportPlan planWith(HevcEncoder encoder) => ExportPlan.forClip(
      duration: duration,
      frameSize: (width: 3840, height: 2160),
      frameRate: 60,
      sourceBitRate: 70000000,
      hasAudio: true,
      encoder: encoder,
    )!;

    final software = planWith(HevcEncoder.x265);
    final hardware = planWith(HevcEncoder.nvenc);
    expect(hardware.encoder, HevcEncoder.nvenc);
    expect(hardware.crf, isNull);
    expect(hardware.qualityRateControl(duration), isNull);
    expect(
      (hardware.width, hardware.height),
      (software.width, software.height),
    );
    expect(hardware.videoBitRate, software.videoBitRate);
    expect(hardware.hardwareRateControl, (
      targetBitRate: 30000000,
      maxBitRate: ExportPlan.maximumVideoBitRate,
      bufferBits: ExportPlan.maximumVideoBitRate,
    ));

    final fallback = hardware.withEncoder(HevcEncoder.x265);
    expect(fallback.encoder, HevcEncoder.x265);
    expect(fallback.crf, 18);
    expect(fallback.videoBitRate, hardware.videoBitRate);
  });

  test('hardware peaks stay within twice the target bitrate', () {
    final plan = ExportPlan.forClip(
      duration: const Duration(seconds: 30),
      frameSize: (width: 1920, height: 1080),
      frameRate: 60,
      hasAudio: true,
      encoder: HevcEncoder.qsv,
    )!;

    final rates = plan.hardwareRateControl;
    expect(rates.targetBitRate, plan.videoBitRate);
    expect(rates.maxBitRate, plan.videoBitRate * 2);
    expect(rates.bufferBits, rates.maxBitRate);
  });

  test('hardware exports signal the Main tier of a sufficient level', () {
    ExportPlan planFor(int width, int height, double frameRate) => ExportPlan(
      width: width,
      height: height,
      frameRate: frameRate,
      videoBitRate: 1000000,
      audioBitRate: 0,
      encoder: HevcEncoder.nvenc,
    );

    final fullHd = planFor(1920, 1080, 60);
    expect(fullHd.mainTierLevel(14000000), (name: '4.1', idc: 123));
    expect(fullHd.mainTierLevel(20000000), (name: '4.1', idc: 123));
    expect(fullHd.mainTierLevel(25000000), (name: '5', idc: 150));
    expect(fullHd.mainTierLevel(37696000), (name: '5.1', idc: 153));
    expect(fullHd.mainTierLevel(ExportPlan.maximumVideoBitRate), (
      name: '5.1',
      idc: 153,
    ));
    final hd = planFor(1280, 720, 60);
    expect(hd.mainTierLevel(9829332).name, '4');
    expect(hd.mainTierLevel(15000000).name, '4.1');
    expect(planFor(1280, 720, 30).mainTierLevel(5000000).name, '3.1');
    expect(planFor(640, 360, 30).mainTierLevel(4000000), (name: '3', idc: 90));
    // The coded picture is padded to multiples of 8, so 1282 x 766 exceeds
    // the Level 3.1 picture size that 1280 x 766 still fits.
    expect(planFor(1280, 766, 30).mainTierLevel(4000000).name, '3.1');
    expect(planFor(1282, 766, 30).mainTierLevel(4000000).name, '4');
    expect(planFor(1080, 1920, 60).mainTierLevel(14000000).name, '4.1');
  });

  test('recorded frame rates snap to standard rates', () {
    ExportPlan planAt(double frameRate) => ExportPlan.forClip(
      duration: const Duration(seconds: 10),
      frameSize: (width: 1920, height: 1080),
      frameRate: frameRate,
      hasAudio: false,
    )!;

    expect(planAt(59.99977).frameRate, 60);
    expect(planAt(59.99977).frameRateArgument, '60');
    // The widest deviation measured in NVIDIA recordings.
    expect(planAt(60.00965).frameRateArgument, '60');
    expect(planAt(59.99361).frameRateArgument, '60');
    expect(planAt(60000 / 1001).frameRateArgument, '60000/1001');
    expect(planAt(30000 / 1001).frameRateArgument, '30000/1001');
    expect(planAt(29.97).frameRateArgument, '30000/1001');
    expect(planAt(24000 / 1001).frameRateArgument, '24000/1001');
    expect(planAt(25).frameRateArgument, '25');
    expect(planAt(47.5).frameRateArgument, '47.5');
    // Higher rates are reduced to 60 fps, or halved to 59.94 fps for NTSC.
    expect(planAt(144).frameRateArgument, '60');
    expect(planAt(120000 / 1001).frameRateArgument, '60000/1001');
  });

  test('zero and unaffordable selections cannot be planned', () {
    for (final duration in [Duration.zero, const Duration(hours: 2)]) {
      expect(ExportPlan.forClip(duration: duration, hasAudio: true), isNull);
    }
  });

  test('long selections can still use the minimum video bitrate', () {
    const duration = Duration(minutes: 40);
    final plan = ExportPlan.forClip(duration: duration, hasAudio: true)!;

    expect(plan.videoBitRate, ExportPlan.minimumVideoBitRate);
    expect(_estimatedBytes(plan, duration), 19200000);
  });

  test('a bitrate retry preserves the frame, audio, and encoder', () {
    for (final (encoder, crf) in [
      (HevcEncoder.x265, 20),
      (HevcEncoder.nvenc, null),
    ]) {
      final original = ExportPlan(
        width: 1920,
        height: 1080,
        frameRate: 30,
        videoBitRate: 6500000,
        audioBitRate: 128000,
        crf: crf,
        encoder: encoder,
      );

      final retry = original.withVideoBitRate(3000000);

      expect((retry.width, retry.height), (original.width, original.height));
      expect(retry.frameRate, original.frameRate);
      expect(retry.audioBitRate, original.audioBitRate);
      expect(retry.videoBitRate, 3000000);
      expect(retry.crf, isNull);
      expect(retry.encoder, encoder);
    }
  });
}

double _estimatedBytes(ExportPlan plan, Duration duration) =>
    (plan.videoBitRate + plan.audioBitRate + ExportPlan.containerBitRate) *
    duration.inMicroseconds /
    8000000;
