import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'frame_decoder.dart';

Future<ui.Image> previewImage(
  PreviewFormat format,
  TransferableTypedData pixels,
) {
  final ready = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels.materialize().asUint8List(),
    format.width,
    format.height,
    ui.PixelFormat.bgra8888,
    ready.complete,
  );
  return ready.future;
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
