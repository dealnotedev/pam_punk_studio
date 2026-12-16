import 'package:material_ui/material_ui.dart';

import '../app/app_settings.dart';
import 'client.dart';
import 'post_form.dart';
import 'post_panel.dart';

export 'post_form.dart' show TikTokDraft;
export 'post_panel.dart' show TikTokPostPanel, TikTokSubmission;

/// Collects the publishing choices for the selection shown in the editor.
class TikTokExportOptions extends StatelessWidget {
  const TikTokExportOptions({
    super.key,
    required this.settings,
    required this.client,
    required this.draft,
    required this.duration,
    required this.onPost,
  });

  final AppSettings settings;
  final TikTokClient client;
  final TikTokDraft draft;
  final Duration duration;
  final ValueChanged<TikTokSubmission>? onPost;

  @override
  Widget build(BuildContext context) {
    final submit = onPost;
    return TikTokPostPanel.options(
      key: ObjectKey(draft),
      client: client,
      draft: draft,
      builder: (accountId, creator, directIssue, disconnect, recheck) =>
          TikTokPostForm(
            settings: settings,
            creator: creator,
            directIssue: directIssue,
            onRecheck: recheck,
            onDisconnect: disconnect,
            draft: draft,
            duration: duration,
            openLink: client.openLink,
            onPost: submit == null
                ? null
                : (post) => submit((
                    client: client,
                    draft: draft,
                    accountId: accountId,
                    username: creator?.username,
                    post: post,
                  )),
          ),
    );
  }
}
