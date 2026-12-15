// Animated imports use the same timeline as text, independent of wall time.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

const _root = 'build/studio_lab/stickers';
const _art = 'tools/studio_lab/flutter/assets/sticker.png';

// These small synthetic fixtures fit in a decoded cache. For longer sources
// the frame index stays resident and the pixel cache needs a byte limit.
class _Frames {
  final int repeats;
  final images = <ui.Image>[];
  final ends = <int>[];

  _Frames(this.repeats);

  static Future<_Frames> read(Uint8List bytes, int byteBudget) async {
    final data = await ui.ImmutableBuffer.fromUint8List(bytes);
    final info = await ui.ImageDescriptor.encoded(data);
    try {
      final frameBytes = info.width * info.height * 4;
      if (frameBytes > byteBudget) throw StateError('Frame too large');
      final codec = await info.instantiateCodec();
      final result = _Frames(codec.repetitionCount);
      try {
        if (codec.frameCount > byteBudget ~/ frameBytes) {
          throw StateError('Sequence too large');
        }
        var end = 0;
        for (var n = 0; n < codec.frameCount; n++) {
          final frame = await codec.getNextFrame();
          result.images.add(frame.image);
          end += frame.duration.inMicroseconds;
          result.ends.add(end);
          if (frame.duration == Duration.zero) break;
        }
        return result;
      } catch (_) {
        result.dispose();
        rethrow;
      } finally {
        codec.dispose();
      }
    } finally {
      info.dispose();
      data.dispose();
    }
  }

  int frameAt(int localUs) {
    if (localUs < 0) throw RangeError.value(localUs);
    if (ends.length == 1) return 0;
    if (ends.last == ends[ends.length - 2]) {
      final index = ends.indexWhere((end) => end > localUs);
      return index == -1 ? images.length - 1 : index;
    }
    if (repeats >= 0 && localUs >= ends.last * (repeats + 1)) {
      return images.length - 1;
    }
    final t = localUs % ends.last;
    return ends.indexWhere((end) => end > t);
  }

  void dispose() {
    for (final image in images) {
      image.dispose();
    }
  }
}

File _make(String ext) {
  final file = File('$_root/turn.$ext');
  final palette = ext == 'gif'
      ? ',split[a][b];[a]palettegen=reserve_transparent=1[p];[b][p]paletteuse=dither=none'
      : '';
  final result = Process.runSync('ffmpeg', [
    '-v',
    'error',
    '-y',
    '-framerate',
    '10',
    '-loop',
    '1',
    '-i',
    _art,
    '-vf',
    "format=rgba,trim=end_frame=4,rotate='0.18*n':c=none,setpts='if(lt(N,2),N,N+2)'$palette",
    '-fps_mode',
    'passthrough',
    '-frames:v',
    '4',
    if (ext == 'webp') ...['-c:v', 'libwebp_anim', '-lossless', '1'],
    '-loop',
    '0',
    file.path,
  ]);
  expect(result.exitCode, 0, reason: result.stderr as String);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Scrubbing follows variable frame durations in GIF and WebP', () async {
    Directory(_root).createSync(recursive: true);
    final rows = StringBuffer(
      'asset,bytes,frames,repeat,ends_ms,rgba_bytes,median_us,p95_us\n',
    );
    for (final path in [_art, _make('gif').path, _make('webp').path]) {
      final bytes = File(path).readAsBytesSync();
      final asset = await _Frames.read(bytes, 2 << 20);
      addTearDown(asset.dispose);
      expect(asset.images.length, path == _art ? 1 : 4);
      final times = <int>[];
      for (var i = 0; i < 30; i++) {
        final timer = Stopwatch()..start();
        final loaded = await _Frames.read(bytes, 2 << 20);
        times.add(timer.elapsedMicroseconds);
        loaded.dispose();
      }
      times.sort();
      final ends = asset.ends.map((e) => e ~/ 1000).join(' ');
      final frameBytes =
          asset.images.first.width * asset.images.first.height * 4;
      rows.writeln(
        '${path.split('/').last},${bytes.length},${asset.images.length},'
        '${asset.repeats},$ends,${frameBytes * asset.images.length},${times[14]},${times[28]}',
      );
      expect(asset.frameAt(0), 0);
      if (path == _art) {
        expect(asset.frameAt(99999999), 0);
        continue;
      }
      expect(asset.repeats, -1);
      expect(asset.ends.take(3), [100000, 400000, 500000]);
      expect(
        [
          for (final t in [
            400000,
            0,
            399999,
            500000,
            99999,
            100000,
            asset.ends.last,
          ])
            asset.frameAt(t),
        ],
        [2, 0, 1, 3, 0, 1, 0],
      );
      await expectLater(_Frames.read(bytes, frameBytes * 3), throwsStateError);
      final a = await asset.images.first.toByteData();
      final b = await asset.images.last.toByteData();
      expect(a!.getUint8(3), 0, reason: 'Top left must be transparent');
      expect(b!.getUint8(3), 0);
      var changed = 0;
      for (var i = 3; i < a.lengthInBytes; i += 4) {
        if (a.getUint8(i) != b.getUint8(i)) changed++;
      }
      expect(changed, greaterThan(500));
    }
    stdout.write(rows);
    File('$_root/imports.csv').writeAsStringSync(rows.toString());
  });
}
