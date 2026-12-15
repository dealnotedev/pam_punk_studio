import 'dart:io';
import 'dart:typed_data';

/// A transparent crop with a half-open interval on the output frame grid.
/// Between entrance and exit, identical frames are stored once. A moving
/// source supplies a frame key for each sample in that interval.
final class VideoOverlay {
  const VideoOverlay({
    required this.left,
    required this.top,
    required this.first,
    required this.end,
    required this.stillStart,
    required this.stillEnd,
    required this.render,
    this.loopFrame,
  }) : assert(first < end),
       assert(first <= stillStart && stillStart <= stillEnd && stillEnd <= end);

  final int left, top;
  final int first, end;
  final int stillStart, stillEnd;
  final int Function(int frame)? loopFrame;
  final Stream<Uint8List> Function(Iterable<int> frames) render;

  Iterable<int> get frames sync* {
    for (var frame = first; frame < end; frame++) {
      yield frame;
      if (loopFrame == null && frame == stillStart && stillEnd > frame) {
        frame = stillEnd - 1;
      }
    }
  }

  String get _timestamps {
    if (loopFrame != null) return 'PTS-STARTPTS+$first';
    final skipped = stillEnd - stillStart - 1;
    if (skipped <= 0 || stillEnd == end) return 'N+$first';
    return 'N+$first+if(gte(N,${stillStart - first + 1}),$skipped,0)';
  }

  /// Reuse files across GIF loops. Each file's duration ends at an absolute
  /// output frame boundary to avoid cumulative rounding at fractional rates.
  Future<String> _animation({
    required String prefix,
    required Directory work,
    required String rate,
    required double frameRate,
    required void Function() checkCancelled,
  }) async {
    final manifest = StringBuffer('ffconcat version 1.0\n');
    final keys = <int, int>{};
    final samples = <int>[];
    int? previous;
    var lastUs = 0;
    for (final frame in frames) {
      final sample = frame >= stillStart && frame < stillEnd
          ? keys.putIfAbsent(loopFrame!(frame), () => frame)
          : frame;
      if (sample == previous) continue;
      if (sample == frame) samples.add(frame);
      if (previous != null) {
        final us =
            ((frame - first) * Duration.microsecondsPerSecond / frameRate)
                .round();
        manifest.writeln('duration ${us - lastUs}us');
        lastUs = us;
      }
      manifest.writeln('file $prefix-$sample.png\noption framerate $rate');
      previous = sample;
    }
    var index = 0;
    await for (final bytes in render(samples)) {
      checkCancelled();
      final name = '$prefix-${samples[index++]}.png';
      await File.fromUri(work.uri.resolve(name)).writeAsBytes(bytes);
    }
    final playlist = '$prefix.ffconcat';
    await File.fromUri(work.uri.resolve(playlist))
        .writeAsString(manifest.toString());
    return playlist;
  }

  /// Materialize sparse PNG streams once for retries and both x265 passes.
  /// FFmpeg holds the last frame until the next timestamp. The enable window
  /// stops that frame from leaking past the end of a layer.
  static Future<List<String>> prepare({
    required List<VideoOverlay> layers,
    List<String> additionalInputs = const [],
    required Directory work,
    required String baseFilter,
    required String rate,
    required double frameRate,
    required void Function() checkCancelled,
  }) async {
    final graph = StringBuffer('[0:V:0]$baseFilter,format=yuv420p[v0]');
    final inputs = <String>[];
    for (final (i, layer) in layers.indexed) {
      checkCancelled();
      final String name;
      if (layer.loopFrame != null) {
        name = await layer._animation(
          prefix: 'layer-$i',
          work: work,
          rate: rate,
          frameRate: frameRate,
          checkCancelled: checkCancelled,
        );
        // Per-file framerate is a concat option. Only generated relative
        // numeric names are written to this manifest.
        inputs.addAll(['-f', 'concat', '-safe', '0']);
      } else {
        name = 'layer-$i.pngs';
        final file = await File.fromUri(work.uri.resolve(name))
            .open(mode: FileMode.write);
        try {
          await for (final bytes in layer.render(layer.frames)) {
            checkCancelled();
            await file.writeFrom(bytes);
          }
        } finally {
          await file.close();
        }
        inputs.addAll(['-f', 'image2pipe', '-framerate', rate]);
      }
      inputs.addAll(['-threads', '1', '-c:v', 'png', '-i', name]);
      final input = i + 1;
      graph.write(
        ";[$input:v]format=yuva420p,setpts='${layer._timestamps}'[a$i];"
        "[v$i][a$i]overlay=x=${layer.left}:y=${layer.top}:alpha=straight:"
        "enable='between(round(t*($rate)),${layer.first},${layer.end - 1})'[v$input]",
      );
    }
    checkCancelled();
    // Keep long filter expressions out of the Windows command line.
    await File.fromUri(work.uri.resolve('layers.graph'))
        .writeAsString(graph.toString());
    return [
      ...inputs,
      ...additionalInputs,
      '-/filter_complex',
      'layers.graph',
      '-map',
      '[v${layers.length}]',
    ];
  }
}
