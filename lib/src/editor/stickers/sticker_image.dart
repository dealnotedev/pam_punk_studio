part of 'sticker_library.dart';

/// Frames arrive fully composited from Flutter's GIF/WebP codec. Sampling by
/// timestamp works in either direction and does not depend on an animation tick.
final class _StickerImage implements StickerSource {
  _StickerImage(this.id, this.label, this._frames, this._ends);

  static const _framePixels = 8 << 20;
  static const _sequencePixels = 32 << 20;
  static const _maxFrames = 180;
  static const _thumbEdge = 96;

  @override
  final String id;
  @override
  final String label;
  @override
  StickerCollection get collection => StickerCollection.imported;
  final List<ui.Image> _frames;
  final List<int> _ends;

  int get pixels => _frames.first.width * _frames.first.height * _frames.length;

  @override
  double get aspectRatio => _frames.first.width / _frames.first.height;
  @override
  Duration get period =>
      _frames.length == 1 ? Duration.zero : Duration(microseconds: _ends.last);

  static String format(Uint8List data) {
    bool matches(List<int> prefix, [int at = 0]) {
      if (data.length < at + prefix.length) return false;
      for (var i = 0; i < prefix.length; i++) {
        if (data[at + i] != prefix[i]) return false;
      }
      return true;
    }

    if (matches(const [137, 80, 78, 71, 13, 10, 26, 10])) return 'png';
    if (matches(const [255, 216, 255])) return 'jpg';
    if (matches('GIF87a'.codeUnits) || matches('GIF89a'.codeUnits)) {
      return 'gif';
    }
    if (matches('RIFF'.codeUnits) && matches('WEBP'.codeUnits, 8)) {
      return 'webp';
    }
    throw StickerImportFailure.unsupported;
  }

  static bool validThumbnail(Uint8List bytes) {
    if (bytes.length < 24 || format(bytes) != 'png') return false;
    final data = ByteData.sublistView(bytes);
    final width = data.getUint32(16);
    final height = data.getUint32(20);
    return width > 0 &&
        width <= _thumbEdge &&
        height > 0 &&
        height <= _thumbEdge;
  }

  static Future<_StickerImage> decode(
    String id,
    String label,
    Uint8List data,
    int remainingPixels,
  ) async {
    format(data);
    final frames = <ui.Image>[];
    final buffer = await ui.ImmutableBuffer.fromUint8List(data);
    ui.ImageDescriptor? info;
    ui.Codec? codec;
    try {
      info = await ui.ImageDescriptor.encoded(buffer);
      final width = info.width;
      final height = info.height;
      final edge = math.max(width, height);
      if (width <= 0 ||
          height <= 0 ||
          edge > 8192 ||
          width * height > 32 << 20) {
        throw StickerImportFailure.imageTooLarge;
      }
      // Camera photos may be bigger than a useful sticker. Ask the codec
      // for the fitted size before requesting any decoded frame.
      final scale = math.min(
        1.0,
        math.min(4096 / edge, math.sqrt(_framePixels / (width * height))),
      );
      final w = math.max(1, (width * scale).floor());
      final h = math.max(1, (height * scale).floor());
      codec = await info.instantiateCodec(targetWidth: w, targetHeight: h);
      final count = codec.frameCount;
      if (count < 1) throw StickerImportFailure.invalidData;
      if (count > 1 && scale < 1) throw StickerImportFailure.imageTooLarge;
      if (count > _maxFrames || w * h * count > _sequencePixels) {
        throw StickerImportFailure.animationTooLarge;
      }
      if (w * h * count > remainingPixels) {
        throw StickerImportFailure.memoryLimit;
      }

      var elapsed = 0;
      final ends = <int>[];
      for (var i = 0; i < count; i++) {
        final frame = await codec.getNextFrame();
        frames.add(frame.image);
        if (frame.image.width * frame.image.height != w * h) {
          throw StickerImportFailure.invalidData;
        }
        // A static frame has no delay. For an animated file without a delay,
        // show that frame for 100 ms so the whole sticker can keep looping.
        elapsed += frame.duration == Duration.zero && count > 1
            ? 100000
            : frame.duration.inMicroseconds;
        ends.add(elapsed);
      }
      return _StickerImage(id, label, frames, ends);
    } catch (error) {
      for (final frame in frames) {
        frame.dispose();
      }
      if (error is StickerImportFailure) rethrow;
      throw StickerImportFailure.invalidData;
    } finally {
      codec?.dispose();
      info?.dispose();
      buffer.dispose();
    }
  }

  @override
  int frameAt(Duration elapsed) {
    if (_frames.length == 1 || elapsed <= Duration.zero) return 0;
    // The sticker layer controls playback length, even for files authored
    // to play a finite number of times.
    final local = elapsed.inMicroseconds % _ends.last;
    var lo = 0;
    var hi = _ends.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_ends[mid] > local) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return lo;
  }

  @override
  void paint(ui.Canvas canvas, ui.Size size, Duration elapsed) {
    final image = _frames[frameAt(elapsed)];
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      ui.Offset.zero & size,
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
  }

  Future<Uint8List> thumbnail() async {
    final frame = _frames.first;
    final ratio = math.min(
      1.0,
      _thumbEdge / math.max(frame.width, frame.height),
    );
    final width = math.max(1, (frame.width * ratio).round());
    final height = math.max(1, (frame.height * ratio).round());
    final recorder = ui.PictureRecorder();
    paint(
      ui.Canvas(recorder),
      ui.Size(width.toDouble(), height.toDouble()),
      Duration.zero,
    );
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(width, height);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StickerImportFailure.invalidData;
      return Uint8List.sublistView(bytes);
    } finally {
      image?.dispose();
      picture.dispose();
    }
  }

  void dispose() {
    for (final frame in _frames) {
      frame.dispose();
    }
  }
}
