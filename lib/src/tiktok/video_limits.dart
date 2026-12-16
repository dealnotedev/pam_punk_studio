/// TikTok limits shared by the export plan, file checks and upload.
abstract final class TikTokVideoLimits {
  // Creators can trim a draft in TikTok to fit their posting limit.
  static const maxDraftSeconds = 600;
  static const maxBytes = 4_000_000_000;
  static const minEdge = 360;
  static const maxEdge = 4096;
  static const minFps = 23;
  static const maxFps = 60;
}
