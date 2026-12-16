import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import '../export/export_card.dart';
import 'client.dart';
import 'post_clip.dart';
import 'post_form.dart';

enum _Step {
  signedOut,
  signingIn,
  loading,
  privateAccountRequired,
  compose,
  processing,
  delayed,
  uncertain,
  complete,
  delivered,
  failed,
  error,
}

/// Immutable destination and account captured before encoding starts.
/// The draft is only used for cleanup, never to read settings after encoding.
typedef TikTokSubmission = ({
  TikTokClient client,
  TikTokDraft draft,
  String accountId,
  String? username,
  TikTokDestination post,
});

typedef TikTokOptionsBuilder = Widget Function(
  String accountId,
  TikTokCreator? creator,
  String? directIssue,
  VoidCallback disconnect,
  VoidCallback recheck,
);

/// The drawer handles sign-in and settings. A successful export opens only
/// the upload and status controls for the submission that started it.
class TikTokPostPanel extends StatefulWidget {
  TikTokPostPanel.upload({
    super.key,
    required TikTokSubmission submission,
    required File this.file,
    required VoidCallback this.onBack,
    this.inspect = PostClip.inspect,
  }) : client = submission.client,
       draft = submission.draft,
       submission = submission,
       _options = null;

  const TikTokPostPanel.options({
    super.key,
    required this.client,
    required this.draft,
    required TikTokOptionsBuilder builder,
  }) : _options = builder,
       submission = null,
       file = null,
       onBack = null,
       inspect = PostClip.inspect;

  final TikTokClient client;
  final TikTokDraft draft;
  final TikTokOptionsBuilder? _options;
  final TikTokSubmission? submission;
  final File? file;
  final VoidCallback? onBack;
  final Future<PostClip> Function(File) inspect;

  @override
  State<TikTokPostPanel> createState() => _TikTokPostPanelState();
}

class _TikTokPostPanelState extends State<TikTokPostPanel> {
  _Step _step = _Step.signedOut;
  TikTokCreator? _creator;
  late String _accountId;
  bool _asDraft = false;
  String? _fileIssue;
  String _error = '';
  Timer? _timer;
  Timer? _deadline;
  int _pollSeconds = 3;
  int _request = 0;
  bool _previous = false;

  TikTokClient get _client => widget.client;

  @override
  void initState() {
    super.initState();
    if (widget.submission case final submission?) {
      unawaited(_submit(submission));
    } else if (_client.connected || _client.transfer.value != null) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _stopPolling();
    if (_step == _Step.signingIn) _client.cancelLogin();
    super.dispose();
  }

  void _problem(Object error) {
    if (!mounted) return;
    _stopPolling();
    if (!_client.connected) widget.draft.clear();
    final code = error is TikTokException ? error.code : 'unavailable';
    setState(() {
      _error = code;
      _step = switch (code) {
        'login_cancelled' => _Step.signedOut,
        'unaudited_client_can_only_post_to_private_accounts'
            when widget.submission?.post is TikTokPost =>
          _Step.privateAccountRequired,
        _ => _Step.error,
      };
    });
  }

  Future<void> _connect() async {
    if (_step == _Step.signingIn) return;
    widget.draft.clear();
    setState(() => _step = _Step.signingIn);
    try {
      await _client.connect();
      if (mounted) await _load();
    } catch (error) {
      _problem(error);
    }
  }

  Future<void> _disconnect() async {
    if (_step == _Step.loading) return;
    final draft = widget.draft;
    setState(() => _step = _Step.loading);
    try {
      await _client.disconnect();
      draft.clear();
      if (mounted) {
        setState(() {
          _previous = false;
          _creator = null;
          _step = _Step.signedOut;
        });
      }
    } catch (error) {
      _problem(error);
    }
  }

  Future<void> _load({bool manual = false}) async {
    if (_step == _Step.loading) return;
    final request = ++_request;
    _stopPolling();
    setState(() => _step = _Step.loading);
    _pollSeconds = 3;
    try {
      // Reopening the drawer during a transfer follows the same upload.
      final active = _client.transfer.value != null;
      if (_client.hasPending || active) _asDraft = _client.pendingDraft;
      if (!active && !manual && _client.hasPending) {
        _previous = widget.submission == null;
        if (!_startDeadline()) return;
      }
      final status = await _client.pending();
      if (!mounted || request != _request) return;
      if (status != null) {
        if (!_previous && !_asDraft && status != TikTokStatus.failed) {
          widget.draft.clear();
        }
        _status(status, manual: manual);
        return;
      }
      _stopPolling();
      // Checking an uncertain upload must never restart it.
      if (widget.onBack case final back?) {
        if (ModalRoute.isCurrentOf(context) != false) back();
        return;
      }
      _previous = false;
      _creator = null;
      _asDraft = false;
      _accountId =
          _client.accountId ?? (throw const TikTokException('unauthorized'));
      try {
        final creator = await _client.creator();
        if (!mounted) return;
        _creator = creator;
        widget.draft.bind(creator);
      } on TikTokException catch (error) {
        // These limits belong to Direct Post. Inbox uploads need only the
        // signed-in account and the user's video.upload grant.
        if (!const {
          'publish_scope_required',
          'unaudited_client_can_only_post_to_private_accounts',
          'spam_risk_too_many_posts',
          'reached_active_user_cap',
        }.contains(error.code)) {
          rethrow;
        }
        if (!mounted) return;
        _error = error.code;
      }
      setState(() => _step = _Step.compose);
    } catch (error) {
      if (request == _request) _problem(error);
    }
  }

  Future<void> _submit(TikTokSubmission submission) async {
    _step = _Step.loading;
    final file = widget.file!;
    final post = submission.post;
    _asDraft = _client.hasPending
        ? _client.pendingDraft
        : post is TikTokInboxDraft;
    try {
      final pending = await _client.pending();
      if (!mounted) return;
      if (pending != null) {
        _previous = true;
        _status(pending);
        return;
      }
      final PostClip clip;
      try {
        clip = await widget.inspect(file);
      } catch (_) {
        throw const TikTokException('invalid_media');
      }
      if (!mounted) return;
      final creator = post is TikTokPost ? await _client.creator() : null;
      // A pop animation can keep this widget mounted after dismissal.
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      if (_client.accountId != submission.accountId) {
        throw const TikTokException('creator_settings_changed');
      }
      if (post is TikTokPost && creator != null) {
        _creator = creator;
        if (creator.username != submission.username) {
          throw const TikTokException('creator_settings_changed');
        }
        if (creator.requiresPrivateAccount) {
          throw const TikTokException(
            'unaudited_client_can_only_post_to_private_accounts',
          );
        }
        if (!creator.allows(post)) {
          throw const TikTokException('creator_settings_changed');
        }
      }
      _fileIssue = clip.issue(context.l10n, creator?.maxDurationSeconds);
      if (_fileIssue != null) throw const TikTokException('invalid_media');
      final status = await _client.publish(
        path: file.path,
        creator: creator,
        post: post,
        durationMs: (clip.video.duration.inMicroseconds / 1000).ceil(),
        size: clip.size,
        modified: clip.modified,
      );
      if (post is TikTokPost && status != TikTokStatus.failed) {
        submission.draft.clear();
      }
      if (mounted) _status(status);
    } catch (error) {
      if (error is TikTokException && error.code == 'pending_post') {
        _previous = true;
      }
      _problem(error);
    }
  }

  void _stopPolling() {
    _timer?.cancel();
    _deadline?.cancel();
    _deadline = null;
  }

  bool _startDeadline() {
    if (_deadline != null) return true;
    final remaining = _client.processingRemaining;
    if (remaining <= Duration.zero) {
      _pause();
      return false;
    }
    _deadline = Timer(remaining, _pause);
    return true;
  }

  void _pause() {
    _stopPolling();
    setState(() => _step = _Step.delayed);
  }

  void _status(TikTokStatus status, {bool manual = false}) {
    // A check in flight at the deadline can still report a final result.
    final paused = manual || _step == _Step.delayed;
    setState(
      () => _step = switch (status) {
        TikTokStatus.processing when paused => _Step.delayed,
        TikTokStatus.processing => _Step.processing,
        TikTokStatus.uncertain => _Step.uncertain,
        TikTokStatus.published => _Step.complete,
        TikTokStatus.delivered => _Step.delivered,
        TikTokStatus.failed => _Step.failed,
      },
    );
    if (_step != _Step.processing) {
      _stopPolling();
      return;
    }
    if (!_startDeadline()) return;
    _timer = Timer(Duration(seconds: _pollSeconds), _poll);
    _pollSeconds = (_pollSeconds * 2).clamp(3, 15);
  }

  Future<void> _poll() async {
    final request = _request;
    try {
      final status = await _client.pending();
      if (!mounted || request != _request) return;
      if (status == null) throw const TikTokException('invalid_response');
      _status(status);
    } catch (error) {
      if (request == _request) _problem(error);
    }
  }

  void _dismiss() {
    if (_step == _Step.loading || _client.transfer.value != null) return;
    // Ignore late responses from a check that outlived the deadline.
    _request++;
    _stopPolling();
    try {
      _client.dismissPending();
      if (!_previous && !_asDraft) widget.draft.clear();
      if (widget.onBack case final back?) {
        back();
      } else {
        unawaited(_load());
      }
    } catch (error) {
      _problem(error);
    }
  }

  String? _directIssue(AppLocalizations l10n) {
    final creator = _creator;
    if (creator == null) return _localizedError(l10n, _error);
    if (creator.requiresPrivateAccount) return l10n.tiktokDirectPrivate;
    if (creator.privacyLevels.any(creator.allowsAudience)) return null;
    return creator.audited
        ? l10n.tiktokNoAudience
        : l10n.tiktokPrivateAudienceMissing;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final storageNotice = _client.sessionSaveFailed
        ? Semantics(
            liveRegion: true,
            child: Text(
              l10n.tiktokSessionNotSaved,
              style: TextStyle(color: theme.textColorSecondary),
            ),
          )
        : null;
    final options = widget._options;
    if (options != null) {
      final panel = _step == _Step.compose
          ? options(
              _accountId,
              _creator,
              _directIssue(l10n),
              _disconnect,
              _load,
            )
          : ExportCard(child: _feedback(l10n, theme));
      if (storageNotice == null) return panel;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [storageNotice, const SizedBox(height: 12), panel],
      );
    }
    if (_step == _Step.privateAccountRequired) {
      return _privateAccountHelp(l10n, theme);
    }
    return _feedback(l10n, theme);
  }

  Widget _privateAccountHelp(AppLocalizations l10n, ThemeData theme) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_creator case final creator?) ...[
              Text(
                '@${creator.username}',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.accentColor,
                ),
              ),
              const SizedBox(height: 6),
            ],
            Semantics(
              liveRegion: true,
              header: true,
              child: Text(
                l10n.tiktokPrivateRequired,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(l10n.tiktokPrivateExplanation),
            const SizedBox(height: 12),
            ColoredBox(
              color: theme.surfaceTertiary,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(l10n.tiktokPrivateSteps),
              ),
            ),
            const SizedBox(height: 16),
            CustomButton(
              text: l10n.tiktokBack,
              style: CustomButtonStyle.primary,
              onTap: widget.onBack,
            ),
            const SizedBox(height: 12),
            Text(
              l10n.tiktokPrivateAlternative,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.textColorSecondary),
            ),
            TextButton(
              onPressed: _disconnect,
              child: Text(l10n.tiktokDisconnect),
            ),
          ],
        ),
      ),
    );
  }

  Widget _feedback(AppLocalizations l10n, ThemeData theme) {
    if (_step == _Step.loading) {
      return ValueListenableBuilder<TikTokTransfer?>(
        valueListenable: _client.transfer,
        builder: (context, transfer, _) => _progress(l10n, theme, transfer),
      );
    }
    final unresolved =
        _step == _Step.delayed ||
        _step == _Step.uncertain ||
        (_step == _Step.error && _client.hasPending);
    final message = switch (_step) {
      _Step.signedOut => l10n.tiktokConnectHint,
      _Step.signingIn => l10n.tiktokWaiting,
      _Step.processing =>
        _asDraft ? l10n.tiktokDraftProcessing : l10n.tiktokProcessing,
      _Step.delayed =>
        _asDraft ? l10n.tiktokDraftDelayed : l10n.tiktokProcessingDelayed,
      _Step.uncertain => l10n.tiktokUncertain,
      _Step.complete => l10n.tiktokPublished,
      _Step.delivered => l10n.tiktokDraftDelivered,
      _Step.failed => _asDraft ? l10n.tiktokDraftFailed : l10n.tiktokFailed,
      _Step.error when _asDraft && _error == 'status_expired' =>
        l10n.tiktokDraftStatusExpired,
      _Step.error when unresolved && _error == 'network_error' =>
        l10n.tiktokStatusUnavailable,
      _Step.error => _fileIssue ?? _localizedError(l10n, _error),
      _Step.loading || _Step.compose || _Step.privateAccountRequired =>
        throw StateError('This step has its own panel'),
    };
    final failed = _step == _Step.error || _step == _Step.failed;
    final complete = _step == _Step.complete || _step == _Step.delivered;
    final connecting = _step == _Step.signingIn;
    final connected = _client.connected;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (connecting || _step == _Step.processing)
          const LinearProgressIndicator()
        else
          PunkIcon(
            failed || unresolved
                ? PunkGlyph.warning
                : complete
                ? PunkGlyph.success
                : PunkGlyph.videoCamera,
            color: failed
                ? theme.colorScheme.error
                : complete
                ? theme.positiveColor
                : theme.accentColor,
            size: 34,
          ),
        const SizedBox(height: 12),
        if (_previous) ...[
          Text(
            _asDraft ? l10n.tiktokDraftPrevious : l10n.tiktokPrevious,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
        ],
        Semantics(
          liveRegion: true,
          child: Text(message, textAlign: TextAlign.center),
        ),
        const SizedBox(height: 16),
        if (unresolved && connected && _client.transfer.value == null) ...[
          CustomButton(
            text: _asDraft ? l10n.tiktokCheckDraft : l10n.tiktokCheckStatus,
            style: CustomButtonStyle.primary,
            onTap: () => _load(manual: true),
          ),
          const SizedBox(height: 12),
          Text(
            _asDraft
                ? l10n.tiktokDraftDismissWarning
                : l10n.tiktokDismissWarning,
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.textColorSecondary),
          ),
          const SizedBox(height: 8),
          CustomButton(
            text: l10n.tiktokDismiss,
            style: CustomButtonStyle.secondary,
            onTap: _dismiss,
          ),
        ] else if (connecting)
          CustomButton(
            text: MaterialLocalizations.of(context).cancelButtonLabel,
            style: CustomButtonStyle.secondary,
            onTap: _client.cancelLogin,
          )
        else if (widget.onBack != null &&
            (complete || failed || unresolved || _step == _Step.signedOut))
          CustomButton(
            text: l10n.tiktokBack,
            style: CustomButtonStyle.primary,
            onTap: widget.onBack,
          )
        else if (_step == _Step.signedOut ||
            ((failed || unresolved) && !connected))
          CustomButton(
            text: l10n.tiktokConnect,
            style: CustomButtonStyle.primary,
            onTap: _connect,
          )
        else if (failed)
          CustomButton(
            text: switch (_step) {
              _Step.error when _error == 'spam_risk_user_banned_from_posting' =>
                l10n.tiktokRecheckAccount,
              _ => l10n.tiktokRetry,
            },
            style: CustomButtonStyle.primary,
            onTap: _load,
          )
        else if (complete)
          CustomButton(
            text: _asDraft ? l10n.tiktokBack : l10n.tiktokNewPost,
            style: CustomButtonStyle.primary,
            onTap: _load,
          ),
        if (widget.onBack == null &&
            connected &&
            !unresolved &&
            (complete || failed))
          TextButton(
            onPressed: _disconnect,
            child: Text(l10n.tiktokDisconnect),
          ),
      ],
    );
  }

  Widget _progress(
    AppLocalizations l10n,
    ThemeData theme,
    TikTokTransfer? transfer,
  ) {
    final message = switch (transfer?.phase) {
      null =>
        widget.submission == null || _client.hasPending
            ? l10n.tiktokLoading
            : l10n.tiktokVerifying,
      TikTokTransferPhase.initializing => l10n.tiktokInitializing,
      TikTokTransferPhase.uploading => l10n.tiktokUploading,
      TikTokTransferPhase.reconnecting => l10n.tiktokReconnecting(
        transfer!.retry,
      ),
      TikTokTransferPhase.verifying => l10n.tiktokConfirmingUpload,
    };
    final progress = transfer?.phase == TikTokTransferPhase.initializing
        ? null
        : transfer?.progress;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LinearProgressIndicator(value: progress),
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Text(message, textAlign: TextAlign.center),
        ),
        if (progress != null) ...[
          const SizedBox(height: 4),
          Text(
            l10n.tiktokUploadProgress((progress * 100).floor()),
            style: theme.textTheme.titleLarge?.copyWith(
              color: theme.accentColor,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
        if (transfer != null) ...[
          const SizedBox(height: 8),
          Text(
            l10n.tiktokKeepOpen,
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.textColorSecondary),
          ),
        ],
      ],
    );
  }
}

String _localizedError(AppLocalizations l10n, String code) => switch (code) {
  'unauthorized' ||
  'forbidden' ||
  'access_token_invalid' ||
  'scope_not_authorized' => l10n.tiktokSignInFailed,
  'login_timeout' => l10n.tiktokTimeout,
  'browser_failed' => l10n.tiktokBrowserError,
  'rate_limit_exceeded' => l10n.tiktokRateLimit,
  'publish_scope_required' => l10n.tiktokPublishPermission,
  'upload_scope_required' => l10n.tiktokUploadPermission,
  'unaudited_client_can_only_post_to_private_accounts' =>
    l10n.tiktokDirectPrivate,
  'spam_risk_too_many_pending_share' => l10n.tiktokDraftLimit,
  'spam_risk_too_many_posts' => l10n.tiktokPostLimit,
  'spam_risk_user_banned_from_posting' => l10n.tiktokPostingRestricted,
  'reached_active_user_cap' => l10n.tiktokCreatorLimit,
  'creator_settings_changed' ||
  'privacy_level_option_mismatch' => l10n.tiktokChanged,
  'file_changed' => l10n.tiktokFileChanged,
  'invalid_media' => l10n.tiktokInvalidClip,
  'invalid_request' || 'invalid_param' => l10n.tiktokRejected,
  'spam_risk_text' => l10n.tiktokCaptionRejected,
  'status_expired' => l10n.tiktokStatusExpired,
  'upload_timeout' => l10n.tiktokUploadTimeout,
  'upload_expired' => l10n.tiktokUploadExpired,
  'upload_failed' => l10n.tiktokUploadFailed,
  'session_cleanup_failed' => l10n.tiktokSessionCleanupFailed,
  _ => l10n.tiktokUnavailable,
};
