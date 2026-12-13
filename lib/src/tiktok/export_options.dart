import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../export/export_card.dart';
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
    required this.summary,
  });

  final TikTokClient client;
  final TikTokDraft draft;
  final Duration duration;
  final VoidCallback? onReview;
  final Widget summary;

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExportCard(child: summary),
          const SizedBox(height: 12),
          TikTokPostPanel.options(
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
          ),
        ],
      ),
    );
  }
}
