/// Direct Post limits shared by the export plan, file checks and upload.
abstract final class TikTokVideoLimits {
  static const maxBytes = 4_000_000_000;
  static const minEdge = 360;
  static const maxEdge = 4096;
  static const minFps = 23;
  static const maxFps = 60;
}
