/// Playback resolution limits. The same limits apply to portrait recordings.
enum PreviewQuality {
  auto(null),
  performance(960),
  balanced(1280),
  high(1920),
  ultra(2560),
  original(null);

  const PreviewQuality(this.longEdge);

  /// Auto follows the player. Original keeps the source dimensions.
  final int? longEdge;
}
