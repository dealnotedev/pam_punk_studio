import 'dart:ui';

/// A sticker has one home collection. Favorites and Recent span all three.
enum StickerCollection { studio, specials, imported }

/// Visual content for a sticker. All times are relative to the layer start.
/// A source is shared across duplicates, preview, frame copy and export.
abstract class StickerSource {
  String get id;
  String get label;
  StickerCollection get collection;
  double get aspectRatio;

  /// A static sticker has a zero period and always returns frame zero.
  Duration get period;

  /// Equal indices describe identical pixels, including across loop seams.
  int frameAt(Duration elapsed);

  /// Paint within the given size at the canvas origin.
  void paint(Canvas canvas, Size size, Duration elapsed);
}
