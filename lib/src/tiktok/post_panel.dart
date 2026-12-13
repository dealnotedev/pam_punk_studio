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
  uploading,
  processing,
  complete,
  failed,
  error,
}

/// Immutable publishing choices captured when the user presses Post to TikTok.
/// The draft is only used for cleanup, never to read settings after encoding.
typedef TikTokSubmission = ({
  TikTokClient client,
  TikTokDraft draft,
  String username,
  TikTokPost post,
});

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
    required Widget Function(TikTokCreator, VoidCallback) builder,
  }) : _options = builder,
       submission = null,
       file = null,
       onBack = null,
       inspect = PostClip.inspect;

  final TikTokClient client;
  final TikTokDraft draft;
  final Widget Function(TikTokCreator, VoidCallback)? _options;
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
  String? _fileIssue;
  String _error = '';
  double? _progress;
  Timer? _timer;
  int _pollSeconds = 3;
  bool _previous = false;
  bool _uncertain = false;

  TikTokClient get _client => widget.client;

  @override
  void initState() {
    super.initState();
    if (widget.submission case final submission?) {
      unawaited(_submit(submission));
    } else if (_client.connected) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_step == _Step.signingIn) _client.cancelLogin();
    super.dispose();
  }

  void _problem(Object error) {
    if (!mounted) return;
    if (!_client.connected) widget.draft.clear();
    final code = error is TikTokException ? error.code : 'unavailable';
    setState(() {
      _error = code;
      if (error is TikTokException && error.terminal) _uncertain = false;
      _step = switch (code) {
        'login_cancelled' => _Step.signedOut,
        'unaudited_client_can_only_post_to_private_accounts' =>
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
          _uncertain = false;
          _creator = null;
          _step = _Step.signedOut;
        });
      }
    } catch (error) {
      _problem(error);
    }
  }

  Future<void> _load() async {
    if (_step == _Step.loading) return;
    setState(() => _step = _Step.loading);
    _timer?.cancel();
    _pollSeconds = 3;
    try {
      // Reconcile a previous upload even when the session was restored.
      final status = await _client.pending();
      if (!mounted) return;
      if (status != null) {
        if (widget.submission == null) _previous = true;
        if (!_previous && status != TikTokStatus.failed) widget.draft.clear();
        _status(status);
        return;
      }
      // Checking an uncertain upload must never restart it.
      if (widget.onBack case final back?) {
        if (ModalRoute.isCurrentOf(context) != false) back();
        return;
      }
      _previous = false;
      _uncertain = false;
      _creator = null;
      final creator = await _client.creator();
      if (!mounted) return;
      _creator = creator;
      widget.draft.bind(creator);
      // SELF_ONLY is offered to both public and private profiles. The
      // public audience is a positive signal of a public profile, even
      // if the creator chooses Only me. Recheck at init via TikTok too.
      if (creator.privacyLevels.contains('PUBLIC_TO_EVERYONE')) {
        setState(() => _step = _Step.privateAccountRequired);
        return;
      }
      setState(() => _step = _Step.compose);
    } catch (error) {
      _problem(error);
    }
  }

  Future<void> _submit(TikTokSubmission submission) async {
    _step = _Step.loading;
    final file = widget.file!;
    final post = submission.post;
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
      final creator = await _client.creator();
      // A pop animation can keep this widget mounted after dismissal.
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      if (creator.username != submission.username ||
          !creator.privacyLevels.contains(post.privacy) ||
          (post.comments && creator.commentDisabled) ||
          (post.duet && creator.duetDisabled) ||
          (post.stitch && creator.stitchDisabled)) {
        throw const TikTokException('creator_settings_changed');
      }
      _creator = creator;
      if (creator.privacyLevels.contains('PUBLIC_TO_EVERYONE')) {
        throw const TikTokException(
          'unaudited_client_can_only_post_to_private_accounts',
        );
      }
      _fileIssue = clip.issue(context.l10n, creator.maxDurationSeconds);
      if (_fileIssue != null) throw const TikTokException('invalid_media');
      setState(() => _step = _Step.uploading);
      final status = await _client.publish(
        path: file.path,
        post: post,
        durationMs: (clip.video.duration.inMicroseconds / 1000).ceil(),
        size: clip.size,
        modified: clip.modified,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      if (status != TikTokStatus.failed) submission.draft.clear();
      if (mounted) _status(status);
    } catch (error) {
      if (error is TikTokException && error.code == 'pending_post') {
        _previous = true;
      }
      _uncertain =
          _step == _Step.uploading &&
          (error is! TikTokException ||
              const {
                'network_error',
                'upload_failed',
                'busy',
                'duplicate_attempt',
                'invalid_response',
                'pending_post',
                'service_unavailable',
                'upstream_unavailable',
              }.contains(error.code));
      _problem(error);
    }
  }

  void _status(TikTokStatus status) {
    _uncertain = status == TikTokStatus.processing;
    setState(
      () => _step = switch (status) {
        TikTokStatus.processing => _Step.processing,
        TikTokStatus.published => _Step.complete,
        TikTokStatus.failed => _Step.failed,
      },
    );
    if (_step == _Step.processing) {
      _timer = Timer(Duration(seconds: _pollSeconds), _poll);
      _pollSeconds = (_pollSeconds * 2).clamp(3, 15);
    }
  }

  Future<void> _poll() async {
    try {
      final status = await _client.pending();
      if (status == null) throw const TikTokException('invalid_response');
      if (mounted) _status(status);
    } catch (error) {
      _problem(error);
    }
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
          ? options(_creator!, _disconnect)
          : ExportCard(
              child: _step == _Step.privateAccountRequired
                  ? _privateAccountHelp(l10n, theme)
                  : _feedback(l10n, theme),
            );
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
              text: widget.onBack == null
                  ? l10n.tiktokRecheckAccount
                  : l10n.tiktokBack,
              style: CustomButtonStyle.primary,
              onTap: widget.onBack ?? _load,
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
    final message = switch (_step) {
      _Step.signedOut => l10n.tiktokConnectHint,
      _Step.signingIn => l10n.tiktokWaiting,
      _Step.loading =>
        widget.submission == null || _uncertain
            ? l10n.tiktokLoading
            : l10n.tiktokVerifying,
      _Step.uploading => l10n.tiktokUploading,
      _Step.processing => l10n.tiktokProcessing,
      _Step.complete => l10n.tiktokPublished,
      _Step.failed => l10n.tiktokFailed,
      _Step.error => _fileIssue ?? _localizedError(l10n, _error),
      _Step.compose || _Step.privateAccountRequired => throw StateError(
        'This step has its own panel',
      ),
    };
    final failed = _step == _Step.error || _step == _Step.failed;
    final complete = _step == _Step.complete;
    final connecting = _step == _Step.signingIn;
    final loading =
        _step == _Step.loading || connecting || _step == _Step.processing;
    final connected = _client.connected;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (loading || _step == _Step.uploading)
          LinearProgressIndicator(
            value: _step == _Step.uploading ? _progress : null,
          )
        else
          PunkIcon(
            failed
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
        if (_previous && _step != _Step.loading)
          Text(l10n.tiktokPrevious, textAlign: TextAlign.center),
        Semantics(
          liveRegion: true,
          child: Text(message, textAlign: TextAlign.center),
        ),
        if (_step == _Step.error && _uncertain)
          Text(l10n.tiktokUncertain, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        if (connecting)
          CustomButton(
            text: MaterialLocalizations.of(context).cancelButtonLabel,
            style: CustomButtonStyle.secondary,
            onTap: _client.cancelLogin,
          )
        else if (widget.onBack != null &&
            (complete ||
                (failed && (!_uncertain || !connected)) ||
                _step == _Step.signedOut))
          CustomButton(
            text: l10n.tiktokBack,
            style: CustomButtonStyle.primary,
            onTap: widget.onBack,
          )
        else if (_step == _Step.signedOut || (failed && !connected))
          CustomButton(
            text: l10n.tiktokConnect,
            style: CustomButtonStyle.primary,
            onTap: _connect,
          )
        else if (failed)
          CustomButton(
            text: _uncertain ? l10n.tiktokCheckStatus : l10n.tiktokRetry,
            style: CustomButtonStyle.primary,
            onTap: _load,
          )
        else if (complete)
          CustomButton(
            text: l10n.tiktokNewPost,
            style: CustomButtonStyle.primary,
            onTap: _load,
          ),
        if (widget.onBack == null && connected && (complete || failed))
          TextButton(
            onPressed: _disconnect,
            child: Text(l10n.tiktokDisconnect),
          ),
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
  'rate_limit_exceeded' ||
  'spam_risk_too_many_posts' ||
  'spam_risk_user_banned_from_posting' ||
  'reached_active_user_cap' => l10n.tiktokLimit,
  'creator_settings_changed' ||
  'privacy_level_option_mismatch' => l10n.tiktokChanged,
  'file_changed' => l10n.tiktokFileChanged,
  'invalid_media' => l10n.tiktokInvalidClip,
  'invalid_request' || 'invalid_param' => l10n.tiktokRejected,
  'spam_risk_text' => l10n.tiktokCaptionRejected,
  'status_expired' => l10n.tiktokStatusExpired,
  'storage_error' => l10n.tiktokStorage,
  'session_cleanup_failed' => l10n.tiktokSessionCleanupFailed,
  _ => l10n.tiktokUnavailable,
};
