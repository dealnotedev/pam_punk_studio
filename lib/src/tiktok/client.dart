import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/windows/tiktok_session_store.dart';
import 'client_transport.dart';
import 'desktop_login.dart';
import 'session_store.dart';
import 'video_limits.dart';

export 'client_transport.dart' show TikTokException;

enum TikTokStatus { processing, published, failed }

abstract final class TikTokAudience {
  static const onlyMe = 'SELF_ONLY';
  static const everyone = 'PUBLIC_TO_EVERYONE';
  static const friends = 'MUTUAL_FOLLOW_FRIENDS';
  static const followers = 'FOLLOWER_OF_CREATOR';

  static const branded = {everyone, friends};
  static const supported = {onlyMe, followers, ...branded};
}

final class TikTokCreator {
  const TikTokCreator({
    required this.nickname,
    required this.username,
    required this.privacyLevels,
    required this.commentDisabled,
    required this.duetDisabled,
    required this.stitchDisabled,
    required this.maxDurationSeconds,
    this.audited = false,
  });

  final String nickname;
  final String username;
  final List<String> privacyLevels;
  final bool commentDisabled;
  final bool duetDisabled;
  final bool stitchDisabled;
  final int maxDurationSeconds;
  final bool audited;

  // Only me is available on both private and public profiles. Before the
  // Direct Post audit even a private video needs a private account.
  bool get requiresPrivateAccount =>
      !audited && privacyLevels.contains(TikTokAudience.everyone);

  bool get canPromoteThirdParty =>
      audited && privacyLevels.any(TikTokAudience.branded.contains);

  bool allowsAudience(String? level, {bool branded = false}) =>
      TikTokAudience.supported.contains(level) &&
      privacyLevels.contains(level) &&
      (audited ||
          (!requiresPrivateAccount && level == TikTokAudience.onlyMe)) &&
      (!branded || TikTokAudience.branded.contains(level));

  bool allows(TikTokPost post) =>
      allowsAudience(post.privacy, branded: post.branded) &&
      !(post.comments && commentDisabled) &&
      !(post.duet && duetDisabled) &&
      !(post.stitch && stitchDisabled);

  factory TikTokCreator._parse(Map<String, dynamic> data) {
    if (data
        case {
          'creator_nickname': String nickname,
          'creator_username': String username,
          'privacy_level_options': List levels,
          'comment_disabled': bool commentDisabled,
          'duet_disabled': bool duetDisabled,
          'stitch_disabled': bool stitchDisabled,
          'max_video_post_duration_sec': int limit,
        }
        when username.isNotEmpty && levels.every((level) => level is String)) {
      return TikTokCreator(
        // Older deployments omit this field. Only a boolean true opts in.
        audited: data['audited'] == true,
        nickname: nickname,
        username: username,
        privacyLevels: List<String>.unmodifiable(levels),
        commentDisabled: commentDisabled,
        duetDisabled: duetDisabled,
        stitchDisabled: stitchDisabled,
        maxDurationSeconds: limit,
      );
    }
    throw const TikTokException('invalid_response');
  }
}

final class TikTokPost {
  const TikTokPost({
    required this.caption,
    required this.privacy,
    this.comments = false,
    this.duet = false,
    this.stitch = false,
    this.ownBrand = false,
    this.branded = false,
    this.aiGenerated = false,
  });

  final String caption;
  final String privacy;
  final bool comments;
  final bool duet;
  final bool stitch;
  final bool ownBrand;
  final bool branded;
  final bool aiGenerated;

  Map<String, Object> _postInfo() => {
    'title': caption,
    'privacy_level': privacy,
    'disable_comment': !comments,
    'disable_duet': !duet,
    'disable_stitch': !stitch,
    'brand_organic_toggle': ownBrand,
    'brand_content_toggle': branded,
    'is_aigc': aiGenerated,
  };
}

abstract interface class TikTokClient {
  static final TikTokClient? shared = DesktopTikTokClient.configured(
    const String.fromEnvironment('PAM_TIKTOK_API'),
  );

  bool get connected;
  bool get sessionSaveFailed;
  Future<void> connect();
  void cancelLogin();
  Future<void> disconnect();
  Future<TikTokCreator> creator();
  Future<void> openLink(Uri uri);

  /// Poll the last attempt, even after reconnecting or restarting the app.
  /// A terminal result is returned once. No video is sent by this method.
  Future<TikTokStatus?> pending();

  /// Sends the verified output of an explicitly requested post.
  Future<TikTokStatus> publish({
    required String path,
    required TikTokCreator creator,
    required TikTokPost post,
    required int durationMs,
    required int size,
    required DateTime modified,
    void Function(double progress)? onProgress,
  });
}

final class DesktopTikTokClient implements TikTokClient {
  DesktopTikTokClient._(
    this._api,
    this._open,
    this._loginTimeout,
    this._store,
    this._now,
  );

  static DesktopTikTokClient? configured(
    String url, {
    Future<void> Function(Uri) open = openTikTokPage,
    Duration loginTimeout = const Duration(minutes: 3),
    TikTokSessionStore? sessionStore,
    DateTime Function()? now,
  }) {
    final origin = Uri.tryParse(url);
    if (origin == null ||
        origin.host.isEmpty ||
        origin.port <= 0 ||
        origin.port > 65535 ||
        origin.userInfo.isNotEmpty ||
        origin.hasQuery ||
        origin.hasFragment ||
        (origin.path.isNotEmpty && origin.path != '/') ||
        (origin.scheme != 'https' &&
            !(origin.scheme == 'http' &&
                origin.host == '127.0.0.1' &&
                origin.hasPort))) {
      return null;
    }
    // Never restore a bearer to a development port that another local process
    // could have acquired between launches.
    final store =
        sessionStore ??
        (Platform.isWindows && origin.scheme == 'https'
            ? WindowsTikTokSessionStore(origin)
            : null);
    return DesktopTikTokClient._(
      TikTokTransport(origin),
      open,
      loginTimeout,
      store,
      now ?? DateTime.now,
    );
  }

  final TikTokTransport _api;
  final Future<void> Function(Uri) _open;
  final Duration _loginTimeout;
  final TikTokSessionStore? _store;
  final DateTime Function() _now;
  DesktopLogin? _login;
  // Read the credential only when a TikTok view actually needs the session.
  late TikTokSession? _session = TikTokSession.restore(
    _store,
    _api.origin,
    _now(),
  );
  bool _sessionSaveFailed = false;
  bool _disconnecting = false;
  bool _publishing = false;
  Future<TikTokStatus?>? _poll;

  @override
  bool get sessionSaveFailed => _sessionSaveFailed;

  @override
  bool get connected => _current != null;

  TikTokSession? get _current {
    final session = _session;
    if (session != null && !session.expiresAt.isAfter(_now())) {
      _forget(session);
      return null;
    }
    return session;
  }

  bool _forget(TikTokSession session) {
    if (_session != session) return true;
    final saved = !_sessionSaveFailed;
    _session = null;
    _sessionSaveFailed = false;
    return !saved || session.forget(_store);
  }

  @override
  Future<void> openLink(Uri uri) => _open(uri);

  @override
  Future<void> connect() async {
    if (_login != null || _disconnecting) throw const TikTokException('busy');
    if (connected) return;
    final login = _login = DesktopLogin();
    try {
      final config = await _api.request('GET', '/v1/config');
      final grant = await login.authorize(
        clientKey: _required(config, 'client_key'),
        open: _open,
        timeout: _loginTimeout,
      );
      final expiresAt = _now().add(TikTokSession.lifetime);
      final data = await _api.request('POST', '/v1/session', body: grant);
      final token = _required(data, 'session');
      if (login.cancelled) {
        // Cancellation can race an exchange already accepted by the server.
        try {
          await _api.request('DELETE', '/v1/session', session: token);
        } on TikTokException {
          // Do not attach a cancelled session, even if cleanup failed.
        }
        throw const TikTokException('login_cancelled');
      }
      final session = TikTokSession(
        token: token,
        origin: _api.origin,
        account: _required(data, 'account_id'),
        expiresAt: expiresAt,
      );
      _session = session;
      final store = _store;
      _sessionSaveFailed = store != null && !session.save(store);
    } finally {
      _login = null;
    }
  }

  @override
  void cancelLogin() => _login?.cancel();

  @override
  Future<void> disconnect() async {
    if (_publishing || _disconnecting || _poll != null) {
      throw const TikTokException('busy');
    }
    final session = _current;
    if (session == null) {
      cancelLogin();
      return;
    }
    _disconnecting = true;
    try {
      await _authorized(session, 'DELETE', '/v1/session');
      final removed = _forget(session);
      await session.remember(null);
      if (!removed) throw const TikTokException('session_cleanup_failed');
    } finally {
      _disconnecting = false;
    }
  }

  TikTokSession get _active {
    if (_disconnecting) throw const TikTokException('busy');
    return _current ?? (throw const TikTokException('unauthorized'));
  }

  Future<Map<String, dynamic>> _authorized(
    TikTokSession session,
    String method,
    String path, {
    Map<String, Object>? body,
  }) async {
    try {
      final response = await _api.request(
        method,
        path,
        session: session.token,
        body: body,
      );
      if (session != _session) throw const TikTokException('unauthorized');
      return response;
    } on TikTokException catch (error) {
      if (error.httpStatus == 401 ||
          error.code == 'unauthorized' ||
          error.code == 'access_token_invalid' ||
          error.code == 'scope_not_authorized') {
        _forget(session);
      }
      rethrow;
    }
  }

  @override
  Future<TikTokCreator> creator() async =>
      TikTokCreator._parse(await _authorized(_active, 'GET', '/v1/creator'));

  @override
  Future<TikTokStatus?> pending() async {
    if (_publishing) return TikTokStatus.processing;
    return _poll ??= _status(_active).whenComplete(() => _poll = null);
  }

  Future<TikTokStatus?> _status(TikTokSession session) async {
    final attempt = await session.attempt();
    if (attempt == null) return null;
    final Map<String, dynamic> data;
    try {
      data = await _authorized(session, 'GET', '/v1/posts/$attempt');
    } on TikTokException catch (error) {
      if (error.code != 'not_found' || error.httpStatus != 404) rethrow;
      // The request never arrived, or the server's retention period elapsed.
      await session.remember(null);
      throw const TikTokException('status_expired', terminal: true);
    }
    final status = switch (data['status']) {
      'PUBLISH_COMPLETE' => TikTokStatus.published,
      'FAILED' => TikTokStatus.failed,
      'INITIALIZING' ||
      'PROCESSING_UPLOAD' ||
      'PROCESSING_DOWNLOAD' ||
      'SEND_TO_USER_INBOX' => TikTokStatus.processing,
      _ => throw const TikTokException('invalid_response'),
    };
    if (status == TikTokStatus.failed &&
        data['fail_reason'] == 'auth_removed') {
      _forget(session);
    }
    if (status != TikTokStatus.processing) await session.remember(null);
    if (status == TikTokStatus.failed) {
      final reason = switch (data['fail_reason']) {
        'file_format_check_failed' ||
        'duration_check_failed' ||
        'frame_rate_check_failed' ||
        'picture_size_check_failed' => 'invalid_media',
        'auth_removed' => 'unauthorized',
        // A failed initialization can be recovered after a lost response.
        'rate_limit_exceeded' => 'rate_limit_exceeded',
        'reached_active_user_cap' => 'reached_active_user_cap',
        'spam_risk_too_many_posts' => 'spam_risk_too_many_posts',
        'spam_risk_user_banned_from_posting' =>
          'spam_risk_user_banned_from_posting',
        'spam_risk_text' => 'spam_risk_text',
        'spam_risk' => 'invalid_request',
        _ => null,
      };
      if (reason != null) throw TikTokException(reason, terminal: true);
    }
    return status;
  }

  @override
  Future<TikTokStatus> publish({
    required String path,
    required TikTokCreator creator,
    required TikTokPost post,
    required int durationMs,
    required int size,
    required DateTime modified,
    void Function(double progress)? onProgress,
  }) async {
    if (_publishing || _poll != null) throw const TikTokException('busy');
    final session = _active;
    if (!creator.allows(post) || post.caption.length > 2200) {
      throw const TikTokException('invalid_request');
    }
    if (!path.toLowerCase().endsWith('.mp4') ||
        size <= 0 ||
        size > TikTokVideoLimits.maxBytes ||
        durationMs <= 0) {
      throw const TikTokException('invalid_media');
    }
    _publishing = true;
    try {
      if (await session.attempt() != null) {
        throw const TikTokException('pending_post');
      }
      final file = File(path);
      await TikTokTransport.checkFile(file, size, modified);
      final attempt = _attemptId();
      // Persist before init so a lost HTTP response cannot start a second post.
      await session.remember(attempt);
      final Map<String, dynamic> response;
      try {
        response = await _authorized(
          session,
          'POST',
          '/v1/posts',
          body: {
            'attempt_id': attempt,
            'video_size': size,
            'duration_ms': durationMs,
            'post_info': post._postInfo(),
            'consent': true,
          },
        );
      } on TikTokException catch (error) {
        final status = error.httpStatus ?? 0;
        if (status >= 400 &&
            status < 500 &&
            status != 408 &&
            error.code != 'duplicate_attempt') {
          await session.remember(null);
        }
        rethrow;
      }
      final url = _required(response, 'upload_url');
      // Earlier backends only initialize single-part uploads.
      final chunkSize = response['chunk_size'] ?? size;
      if (chunkSize is! int) throw const TikTokException('invalid_response');
      try {
        await _api.upload(
          url,
          file: file,
          modified: modified,
          size: size,
          chunkSize: chunkSize,
          onProgress: onProgress,
        );
      } on TikTokException catch (error) {
        // A local read failure cannot have provided the complete PUT body.
        if (error.code == 'file_changed') await session.remember(null);
        rethrow;
      }
      return TikTokStatus.processing;
    } finally {
      _publishing = false;
    }
  }
}

String _required(Map<String, dynamic> data, String field) {
  final value = data[field];
  if (value is String && value.isNotEmpty) return value;
  throw const TikTokException('invalid_response');
}

String _attemptId() {
  final random = Random.secure();
  return base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
}

// The attempt reference must survive reauthentication for this account.
// Only this non-secret reference belongs in preferences.
extension _PendingPost on TikTokSession {
  String get key =>
      'tiktok_pending_${sha256.convert(utf8.encode('${origin.origin}/$account'))}';

  Future<String?> attempt() async {
    try {
      final value = await SharedPreferencesAsync().getString(key);
      if (value == null || RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(value)) {
        return value;
      }
    } catch (_) {
      throw const TikTokException('storage_error');
    }
    throw const TikTokException('storage_error');
  }

  Future<void> remember(String? id) async {
    try {
      final preferences = SharedPreferencesAsync();
      if (id == null) {
        await preferences.remove(key);
      } else {
        await preferences.setString(key, id);
      }
    } catch (_) {
      throw const TikTokException('storage_error');
    }
  }
}
