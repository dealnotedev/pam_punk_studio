import 'dart:convert';

/// A single protected desktop credential scoped to one backend origin.
abstract interface class TikTokSessionStore {
  String? read();
  void write(String value);
  void clear();
}

/// Pam Punk Studio's opaque session. TikTok OAuth credentials stay on the server.
final class TikTokSession {
  const TikTokSession({
    required this.origin,
    required this.token,
    required this.account,
    required this.expiresAt,
  });

  // Match sessionLifetime in backend/internal/service/store.go. Opening the app
  // must never extend the login, and the service may invalidate it sooner.
  static const lifetime = Duration(hours: 24);
  static final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,256}$');

  final Uri origin;
  final String token;
  final String account;
  final DateTime expiresAt;

  String _encode() => jsonEncode({
    'origin': origin.origin,
    'session': token,
    'account_id': account,
    'expires_at': expiresAt.millisecondsSinceEpoch,
  });

  static TikTokSession? restore(
    TikTokSessionStore? store,
    Uri origin,
    DateTime now,
  ) {
    if (store == null) return null;
    try {
      final value = store.read();
      if (value == null) return null;
      try {
        if (jsonDecode(value) case {
          'origin': String savedOrigin,
          'session': String token,
          'account_id': String account,
          'expires_at': int expiry,
        }) {
          if (savedOrigin != origin.origin) return null;
          if (_identifier.hasMatch(token) &&
              _identifier.hasMatch(account) &&
              expiry > now.millisecondsSinceEpoch &&
              expiry <= now.add(lifetime).millisecondsSinceEpoch) {
            return TikTokSession(
              origin: origin,
              token: token,
              account: account,
              expiresAt: DateTime.fromMillisecondsSinceEpoch(
                expiry,
                isUtc: true,
              ),
            );
          }
        }
      } on FormatException {
        // Never expose input from a malformed credential in an error.
      }
      if (store.read() == value) store.clear();
    } catch (_) {
      // A locked or unavailable vault must not prevent interactive login.
    }
    return null;
  }

  bool save(TikTokSessionStore store) {
    try {
      store.write(_encode());
      return true;
    } catch (_) {
      return false;
    }
  }

  bool forget(TikTokSessionStore? store) {
    if (store == null) return true;
    try {
      // A second instance may have signed into a newer session.
      if (store.read() == _encode()) store.clear();
      return true;
    } catch (_) {
      return false;
    }
  }
}
