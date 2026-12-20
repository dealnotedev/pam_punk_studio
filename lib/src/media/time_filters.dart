import 'dart:math' as math;

import 'audio_mix.dart';
import 'frame_grid.dart';
import 'time_plan.dart';

/// FFmpeg graphs for export. All endpoints are rounded
/// on the absolute grid so adjacent edits cannot accumulate a frame of drift.
final class TimeFilters {
  const TimeFilters(this.plan);
  final TimePlan plan;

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
    final total = math.max(
      1,
      (plan.duration.inMicroseconds * fps / 1000000).round(),
    );
    // Pass edges use the same frame rule as layers and effects.
    int frame(Duration d) => math.min(total, outputFrame(d, fps));
    final sourceRate = sourceFps ?? fps;
    int source(Duration d) => (d.inMicroseconds * sourceRate / 1000000).round();
    int end(TimePass pass) =>
        pass.end == plan.duration ? total : frame(pass.end);
    final input = math.max(1, source(plan.passes.last.to));
    final parts = <String>[];
    var scratchBytes = 0;
    for (var i = 0; i < plan.passes.length; i++) {
      final pass = plan.passes[i];
      final int first, last;
      final shift = pass.from - pass.start;
      // How far into its first recording frame an uninterrupted pass starts,
      // in recording frames.
      var phase = 0.0;
      if (pass.uninterrupted) {
        // Footage between edits keeps the recording's frames, like the
        // preview clock: each output frame shows the recording frame on
        // screen at its time. At equal rates the pass is not retimed.
        final at = frame(pass.start);
        first = footageFrame(at, shift, fps, sourceRate).clamp(0, input - 1);
        // Output frame times are not rounded here. Like the frame rule,
        // allow half a microsecond.
        final time = shift.inMicroseconds + at * 1000000 / fps + .5;
        phase = (time * sourceRate / 1000000 - first).clamp(0.0, .999999);
        // The recording frames the pass shows after its first, by the same
        // rule as the retiming below.
        final count = end(pass) - at;
        final shown = sourceRate == fps
            ? count - 1
            : (phase + (count - 1 + .000001) * sourceRate / fps).floor();
        last = first + math.max(1, shown + 1);
      } else {
        // A hold shows the frame on screen at its start, on the recording's
        // own frames like the preview, also when the export has fewer.
        first = pass.freeze
            ? footageFrame(
                frameShown(pass.start, sourceRate),
                shift,
                sourceRate,
              ).clamp(0, input - 1)
            : math.min(input - 1, source(pass.from));
        last = math.max(first + 1, source(pass.to));
      }
      final length = last - first;
      var limit = i + 1;
      var backwards = pass.reverse ? 1 : 0;
      // FFmpeg's reverse filter and the queued legs of a split retain
      // decoded frames. For long intervals keep one seekable copy on disk.
      // Use actual output dimensions after cropping and scaling.
      final large = length * pixels * 3 ~/ 2 > 256 * 1024 * 1024;
      if (large && !pass.uninterrupted) {
        while (limit < plan.passes.length) {
          final next = plan.passes[limit];
          if (next.uninterrupted ||
              next.from != pass.from ||
              next.to != pass.to) {
            break;
          }
          if (next.reverse) backwards |= 1 << (limit - i);
          limit++;
        }
      }
      final slot = i;
      final plays = limit - slot;
      i = limit - 1;
      final n = end(plan.passes[i]) - frame(pass.start);
      if (n <= 0) continue;
      // Pass edges are computed once over the whole output plan, never per
      // group, so export switches plays on the same frames as the preview
      // clock. The plays of one repeat can differ by a frame: three 803 ms
      // plays at 30 fps take 25, 24 and 23 frames, 72 in all.
      final spans = [
        for (var j = slot; j < limit; j++)
          end(plan.passes[j]) - frame(plan.passes[j].start),
      ];
      final onDisk = large && (pass.reverse || plays > 1);
      if (onDisk) scratchBytes += length * pixels * 3 ~/ 2;
      final filters = [
        'trim=start_frame=$first:end_frame=${pass.freeze ? first + 1 : last}',
        if (onDisk)
          'pamloop=slot=$slot:plays=$plays:backwards=$backwards'
        else if (pass.reverse)
          'reverse',
        if (sourceFps != null && sourceFps != fps) 'settb=expr=1/($rate)',
        'setpts=N',
      ];
      // Retime when any play differs from the source length, even if the
      // total matches.
      if (!pass.freeze && (pass.ramp || spans.any((s) => s != length))) {
        // Place each sample at the first output frame that reaches it.
        // Duplicate timestamps discard intervening samples at high speeds.
        final a = pass.initial;
        final b = pass.finalRate;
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
          position = 'max(0,(N-${phase.toStringAsFixed(9)})*$fps/$sourceRate)';
        } else if (pass.ramp) {
          position =
              'N*$n*($a+$b)/($length*($a+sqrt($a*$a*(1-N/$length)+$b*$b*N/$length)))';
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

  /// Resample the original soundtrack only. Each ramp is integrated over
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
        final rate = (48000 * (to - from) / length).round().clamp(6000, 384000);
        parts.add(
          [
            'atrim=start_sample=$from:end_sample=${pass.mute ? from + 1 : math.max(from + 1, to)}',
            'asetpts=PTS-STARTPTS',
            if (pass.mute)
              'volume=0'
            else ...[
              if (pass.reverse) 'areverse',
              if (rate != 48000) ...['asetrate=$rate', 'aresample=48000'],
            ],
            'apad=whole_len=$length',
            'atrim=end_sample=$length',
            'asetpts=N/SR/TB',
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
