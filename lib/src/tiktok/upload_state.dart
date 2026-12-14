enum TikTokStatus { processing, published, failed, uncertain }

enum TikTokTransferPhase { initializing, uploading, reconnecting, verifying }

/// Local transfer state shared by the export dialog and the drawer.
final class TikTokTransfer {
  const TikTokTransfer(this.phase, {this.progress = 0, this.retry = 0});

  final TikTokTransferPhase phase;
  final double progress;
  final int retry;
}

/// A missing byte count gives no evidence that a range is safe to resend.
typedef TikTokPostCheck = ({TikTokStatus status, int? uploadedBytes});
