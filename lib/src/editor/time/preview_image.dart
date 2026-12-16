import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'frame_decoder.dart';

typedef PreviewPixelDecoder = Future<ui.Image> Function(
  PreviewFormat format,
  Uint8List pixels,
);

// Await the raw image APIs directly so buffer, codec and frame errors reach
// the caller. The callback-only convenience API has no failure callback.
Future<ui.Image> _decode(PreviewFormat format, Uint8List pixels) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: format.width,
      height: format.height,
      pixelFormat: ui.PixelFormat.bgra8888,
    );
    codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

Future<ui.Image> previewImage(
  PreviewFormat format,
  TransferableTypedData pixels, {
  PreviewPixelDecoder? decode,
  Future<void>? cancelled,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final bytes = pixels.materialize().asUint8List();
  if (bytes.length != format.bytes) {
    throw const FormatException('Incomplete preview frame');
  }
  final result = Completer<ui.Image>();
  void fail(Object error, [StackTrace? stack]) {
    if (!result.isCompleted) result.completeError(error, stack);
  }

  final timer = Timer(timeout, () {
    fail(TimeoutException('Preview image upload timed out', timeout));
  });
  try {
    (decode ?? _decode)(format, bytes).then<void>((image) {
      if (result.isCompleted) {
        image.dispose();
      } else {
        result.complete(image);
      }
    }, onError: fail);
    cancelled?.then((_) => fail(StateError('Preview image cancelled')));
    return await result.future;
  } finally {
    timer.cancel();
  }
}

/// Takes ownership of the frame and releases it after encoding.
Future<Uint8List?> encodePreviewPng(ui.Image frame) async {
  try {
    final bytes = await frame.toByteData(format: ui.ImageByteFormat.png);
    return bytes?.buffer.asUint8List();
  } finally {
    frame.dispose();
  }
}
