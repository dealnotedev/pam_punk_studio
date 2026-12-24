import 'dart:math' as math;

import '../export/frame_interpolation.dart';
import 'audio_mix.dart';
import 'frame_grid.dart';
import 'speed_curve.dart';
import 'time_plan.dart';

/// FFmpeg graphs for export. All endpoints are rounded
/// on the absolute grid so adjacent edits cannot accumulate a frame of drift.
final class TimeFilters {
  const TimeFilters(
    this.plan, {
    this.interpolation = FrameInterpolation.repeat,
  });
  final TimePlan plan;
  final FrameInterpolation interpolation;

  String video(
    String rate,
    double fps, {
    required int pixels,
    double? sourceFps,
  }) => prepareVideo(rate, fps, pixels: pixels, sourceFps: sourceFps).graph;

  /// Compile the graph and its disk requirement together so that they
  /// always share the same frame rounding and repeat grouping.
  ({String graph, int scratchBytes}) prepareVideo(
    String rate,
    double fps, {
    required int pixels,
    double? sourceFps,
  }) {
    final grid = FrameGrid(Duration.zero, plan.duration, fps);
    final sourceRate = sourceFps ?? fps;
    final parts = <String>[];
    final preset = switch (interpolation) {
      FrameInterpolation.repeat => null,
      FrameInterpolation.rifeBalanced => 'balanced',
      FrameInterpolation.rifeMaxQuality => 'max_quality',
    };
    var scratchBytes = 0;
    var i = 0;
    while (i < plan.passes.length) {
      final slot = i++;
      final pass = plan.passes[slot];
      final frames = plan.frames(slot, grid, sourceFps: sourceRate);
      final first = frames.first;
      final length = frames.input;
      final trim = 'trim=start_frame=$first:end_frame=${first + length}';
      // Give RIFE the recorded frames before retiming introduces duplicates.
      if (preset != null && frames.canInterpolate) {
        parts.add(
          '$trim,pamrife=input_frames=$length:output_frames=${frames.output}'
          ':fps=$rate:preset=$preset',
        );
        continue;
      }
      // Three 803 ms plays at 30 fps take 25, 24 and 23 frames, 72 in all.
      var n = frames.output;
      final spans = [n];
      var backwards = pass.reverse ? 1 : 0;
      // FFmpeg's reverse filter and the queued legs of a split retain
      // decoded frames. For long intervals keep one seekable copy on disk.
      // Use actual output dimensions after cropping and scaling.
      final large = length * pixels * 3 ~/ 2 > 256 * 1024 * 1024;
      if (large && !pass.uninterrupted) {
        while (i < plan.passes.length) {
          final next = plan.passes[i];
          if (next.uninterrupted ||
              next.from != pass.from ||
              next.to != pass.to) {
            break;
          }
          final nextFrames = plan.frames(i, grid, sourceFps: sourceRate);
          if (preset != null && nextFrames.canInterpolate) break;
          if (next.reverse) backwards |= 1 << spans.length;
          final count = nextFrames.output;
          spans.add(count);
          n += count;
          i++;
        }
      }
      if (n <= 0) continue;
      final plays = spans.length;
      final onDisk = large && (pass.reverse || plays > 1);
      if (onDisk) scratchBytes += length * pixels * 3 ~/ 2;
      final filters = [
        trim,
        if (onDisk)
          'pamloop=slot=$slot:plays=$plays:backwards=$backwards'
        else if (pass.reverse)
          'reverse',
        if (sourceRate != fps) 'settb=expr=1/($rate)',
        'setpts=N',
      ];
      // Retime when any play differs from the source length, even if the
      // total matches.
      if (!pass.freeze && (pass.ramp || spans.any((s) => s != length))) {
        // Place each sample at the first output frame that reaches it.
        // Duplicate timestamps discard intervening samples at high speeds.
        final String position;
        if (plays > 1) {
          // pamloop streams equal-length copies from one scratch file.
          // Integrate the progress of each copy on its own output span.
          // Three 817 ms passes at 30 fps need 25, 25 and 24 frames.
          position = [
            for (final (k, span) in spans.indexed)
              'clip(N-${k * length},0,$length)*$span/$length',
          ].join('+');
        } else if (pass.uninterrupted) {
          // Each recording frame from its own start, at the exact ratio of
          // the rates, so no frame lags behind the one on screen.
          position =
              'max(0,(N-${frames.phase.toStringAsFixed(9)})*$fps/$sourceRate)';
        } else if (pass.ramp) {
          position = _rampPosition(pass, length, n);
        } else {
          position = 'N*$n/$length';
        }
        filters.addAll([
          'tpad=stop_mode=clone:stop=1',
          "setpts='ceil($position-0.000001)'",
          'fps=$rate',
        ]);
      }
      filters.addAll([
        'tpad=stop_mode=clone:stop=$n',
        'trim=end_frame=$n',
        'setpts=N',
      ]);
      parts.add(filters.join(','));
    }
    final graph =
        'format=yuv420p,tpad=stop_mode=clone:stop=1,'
        '${_join(parts, audio: false)},settb=expr=1/($rate),setpts=N,fps=$rate';
    return (graph: graph, scratchBytes: scratchBytes);
  }

  static String _rampPosition(TimePass pass, int input, int output) {
    final a = pass.initial;
    final b = pass.finalRate;
    // Find the first output frame that reaches input frame N. Search
    // integer frames so exact ties use the same tolerance as TimePlan.
    // Each iteration halves [low, high] in registers 0 and 1. Register 2
    // holds the midpoint frame, and register 3 its normalized video time.
    const t = 'ld(3)';
    final String progress;
    switch (pass.curve) {
      case SpeedCurve.linear:
        // The linear ramp has a direct inverse.
        return 'N*$output*($a+$b)/($input*($a+sqrt($a*$a*(1-N/$input)+$b*$b*N/$input)))';
      case SpeedCurve.easeIn:
        progress = '$t*$t/3';
      case SpeedCurve.easeOut:
        progress = '$t*(1-$t/3)';
      case SpeedCurve.easeInOut:
        progress = '$t*$t*(1-$t/2)';
    }
    final mean = pass.curve.meanSpeed(a, b);
    final source = '$t*($a+($b-$a)*($progress))/$mean*$input';
    return 'st(0,0);st(1,$output);'
        'while(lt(ld(0),ld(1)),'
        'st(2,floor((ld(0)+ld(1))/2));st(3,ld(2)/$output);'
        'if(lt($source+0.000001,N),st(0,ld(2)+1),st(1,ld(2))));ld(0)';
  }

  /// Keep every stage within atempo's overlap range. Ratios above 2 skip
  /// samples, while ratios below 0.5 are unsupported.
  static List<String> tempoFilters(double rate) {
    if (!rate.isFinite || rate <= 0) throw ArgumentError.value(rate);
    final filters = <String>[];
    while (rate < .5) {
      filters.add('atempo=0.5');
      rate *= 2;
    }
    while (rate > 2) {
      filters.add('atempo=2');
      rate /= 2;
    }
    if (rate != 1) filters.add('atempo=$rate');
    return filters;
  }

  /// Preview and export both start a pass at PTS zero, trimmed to
  /// [inputLength] stereo frames at 48 kHz. End on the exact output grid.
  static List<String> speedFilters({
    required int inputLength,
    required int length,
    required double rate,
    required bool preservePitch,
  }) {
    final filters = <String>[];
    if (!preservePitch) {
      final sampleRate = (48000 * inputLength / length).round().clamp(
        6000,
        384000,
      );
      if (sampleRate != 48000) {
        filters.addAll(['asetrate=$sampleRate', 'aresample=48000']);
      }
    } else if (rate != 1 && inputLength > 0) {
      // At 48 kHz atempo uses a 2048-sample window. Below half a
      // window it can return no audio. Keep those samples at their
      // original pitch, repeating the short fragment only if necessary.
      const window = 2048;
      if (math.min(inputLength, length) <= window ~/ 2) {
        if (length > inputLength) {
          filters.add(_repeatAudio((length / inputLength).ceil()));
        }
      } else {
        // The final overlap can run short, especially across three
        // stages. Reflect a bounded tail to give atempo lookahead
        // without replaying a word or borrowing from the next edit.
        const tail = 4 * window;
        final from = math.max(0, inputLength - tail);
        filters.add(
          'asplit=2[body][copy];[copy]atrim=start_sample=$from,areverse,'
          'asetpts=PTS-STARTPTS,apad=whole_len=$tail[tail];'
          '[body][tail]concat=n=2:v=0:a=1',
        );
        filters.addAll(tempoFilters(rate));
      }
    }
    return [...filters, ..._fitAudio(length)];
  }

  static String _repeatAudio(int copies) {
    final labels = List.generate(copies, (i) => '[copy$i]').join();
    return 'asplit=$copies$labels;${labels}concat=n=$copies:v=0:a=1';
  }

  static List<String> _fitAudio(int length) => [
    'apad=whole_len=$length',
    'atrim=end_sample=$length',
    'asetpts=N/SR/TB',
  ];

  /// Retime the original soundtrack only. Each ramp is integrated over
  /// small output windows with exact 48 kHz boundaries. Repeated sounds and
  /// ducking are mixed after this step, on the output clock.
  String get audio {
    final parts = <String>[];
    for (final pass in plan.passes) {
      final count = pass.ramp && !pass.mute
          ? (pass.output.inMicroseconds / 30000).ceil().clamp(1, 64)
          : 1;
      for (var i = 0; i < count; i++) {
        final a = i / count;
        final b = (i + 1) / count;
        final from = audioFrame(
          pass.from + pass.input * pass.sourceFraction(a),
        );
        final to = audioFrame(pass.from + pass.input * pass.sourceFraction(b));
        final length =
            audioFrame(pass.start + pass.output * b) -
            audioFrame(pass.start + pass.output * a);
        if (length <= 0) continue;
        parts.add(
          [
            'atrim=start_sample=$from:end_sample=${pass.mute ? from + 1 : math.max(from + 1, to)}',
            'asetpts=PTS-STARTPTS',
            if (pass.mute) ...[
              'volume=0',
              ..._fitAudio(length),
            ] else ...[
              if (pass.reverse) 'areverse',
              ...speedFilters(
                inputLength: to - from,
                length: length,
                rate: pass.initial,
                preservePitch: pass.preservePitch,
              ),
            ],
          ].join(','),
        );
      }
    }
    final samples = audioFrame(plan.passes.last.to) + 1;
    return '[0:a:0]atrim=start=0,aresample=48000:first_pts=0,'
        'aformat=sample_fmts=fltp:channel_layouts=stereo,apad=whole_len=$samples,'
        '${_join(parts, audio: true)},asetpts=N/SR/TB';
  }

  static String _join(List<String> parts, {required bool audio}) {
    if (parts.length == 1) return parts.single;
    final name = audio ? 'ta' : 'tv';
    final graph = StringBuffer('${audio ? 'a' : ''}split=${parts.length}');
    for (var i = 0; i < parts.length; i++) {
      graph.write('[$name$i]');
    }
    for (final (i, part) in parts.indexed) {
      graph.write(';[$name$i]$part[${name}out$i]');
    }
    graph.write(';');
    for (var i = 0; i < parts.length; i++) {
      graph.write('[${name}out$i]');
    }
    graph.write('concat=n=${parts.length}:${audio ? 'v=0:a=1' : 'v=1:a=0'}');
    return graph.toString();
  }
}
