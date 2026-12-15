import 'dart:math' as math;

import 'audio_mix.dart';
import 'time_plan.dart';

/// FFmpeg graphs for the preview and final render. All endpoints are rounded
/// on the absolute grid so adjacent edits cannot accumulate a frame of drift.
final class TimeFilters {
  const TimeFilters(this.plan);
  final TimePlan plan;

  String video(String rate, double fps, {required int pixels}) {
    int frame(Duration d) => (d.inMicroseconds * fps / 1000000).round();
    final total = math.max(1, frame(plan.duration));
    final input = math.max(1, frame(plan.passes.last.to));
    final parts = <String>[];
    for (var i = 0; i < plan.passes.length; i++) {
      final pass = plan.passes[i];
      final first = math.min(input - 1, frame(pass.from));
      final last = math.max(first + 1, frame(pass.to));
      // FFmpeg's reverse filter and the queued legs of a split retain
      // decoded frames. For long intervals keep one seekable copy on disk.
      // Use actual output dimensions, including any crop and preview scale.
      if ((last - first) * pixels * 3 ~/ 2 > 256 * 1024 * 1024) {
        var limit = i + 1;
        var backwards = pass.reverse ? 1 : 0;
        while (limit < plan.passes.length) {
          final next = plan.passes[limit];
          if (next.from != pass.from || next.to != pass.to) break;
          if (next.reverse) backwards |= 1 << (limit - i);
          limit++;
        }
        if (pass.reverse || limit > i + 1) {
          final end = frame(plan.passes[limit - 1].end);
          final count = end - frame(pass.start);
          parts.add(
            'trim=start_frame=$first:end_frame=$last,'
            'pamloop=slot=$i:plays=${limit - i}:backwards=$backwards,'
            'tpad=stop_mode=clone:stop=$count,trim=end_frame=$count,setpts=N',
          );
          i = limit - 1;
          continue;
        }
      }
      final n = pass.end == plan.duration
          ? total - frame(pass.start)
          : frame(pass.end) - frame(pass.start);
      if (n <= 0) continue;
      final length = last - first;
      final filters = [
        'trim=start_frame=$first:end_frame=${pass.freeze ? first + 1 : last}',
        if (pass.reverse) 'reverse',
        'setpts=N',
      ];
      if (!pass.freeze && (pass.ramp || n != length)) {
        // Place each sample at the first output frame that reaches it.
        // Duplicate timestamps discard intervening samples at high speeds.
        final a = pass.initial;
        final b = pass.finalRate;
        final position = pass.ramp
            ? 'N*$n*($a+$b)/($length*($a+sqrt($a*$a*(1-N/$length)+$b*$b*N/$length)))'
            : 'N*$n/$length';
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
    return 'format=yuv420p,tpad=stop_mode=clone:stop=1,'
        '${_join(parts, audio: false)},settb=expr=1/($rate),setpts=N,fps=$rate';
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
