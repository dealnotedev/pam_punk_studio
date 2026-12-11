/// How exports trade encoding speed for detail.
enum ExportSpeed {
  /// Encode with a hardware HEVC encoder when one is available.
  fast,

  /// Encode with x265 on the CPU.
  quality,
}
