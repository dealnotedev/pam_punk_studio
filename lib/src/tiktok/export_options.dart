import 'package:material_ui/material_ui.dart';

import 'client.dart';
import 'post_form.dart';
import 'post_panel.dart';

export 'post_form.dart' show TikTokDraft;

/// Settings for the current trim. Reviewing only starts local encoding.
/// The separate preview is the only place that can publish a video.
class TikTokExportOptions extends StatelessWidget {
  const TikTokExportOptions({
    super.key,
    required this.client,
    required this.draft,
    required this.duration,
    required this.onReview,
  });

  final TikTokClient client;
  final TikTokDraft draft;
  final Duration duration;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    return TikTokPostPanel.options(
      key: ObjectKey(draft),
      client: client,
      draft: draft,
      builder: (creator, disconnect) => TikTokPostForm.options(
        creator: creator,
        onDisconnect: disconnect,
        draft: draft,
        duration: duration,
        onReview: onReview,
      ),
    );
  }
}
