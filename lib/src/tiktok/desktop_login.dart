import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'client_transport.dart';

Future<void> openTikTokPage(Uri uri) async {
  if (!Platform.isWindows ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      !(uri.host == 'tiktok.com' || uri.host.endsWith('.tiktok.com'))) {
    throw const TikTokException('browser_failed');
  }
  try {
    final result = using(
      (arena) => ShellExecute(
        null,
        arena.pcwstr('open'),
        arena.pcwstr(uri.toString()),
        null,
        null,
        SW_SHOWNORMAL,
      ),
    );
    if (result.address <= 32) throw const TikTokException('browser_failed');
  } catch (_) {
    throw const TikTokException('browser_failed');
  }
}

/// One short-lived loopback listener and PKCE verifier per sign-in.
final class DesktopLogin {
  final _cancel = Completer<void>();
  bool get cancelled => _cancel.isCompleted;
  void cancel() {
    if (!cancelled) _cancel.complete();
  }

  Future<Map<String, Object>> authorize({
    required String clientKey,
    required Future<void> Function(Uri) open,
    required Duration timeout,
  }) async {
    if (cancelled) throw const TikTokException('login_cancelled');
    final state = _nonce();
    final verifier = _nonce();
    HttpServer? server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (cancelled) throw const TikTokException('login_cancelled');
      final redirect = Uri.http('127.0.0.1:${server.port}', '/callback/');
      final callback = Completer<String?>();
      var received = false;
      server.listen(
        (request) {
          final Map<String, List<String>> params;
          try {
            params = request.uri.queryParametersAll;
          } on FormatException {
            _reply(request, 400, 'Invalid sign-in request.').ignore();
            return;
          }
          final hosts = request.headers[HttpHeaders.hostHeader];
          final valid =
              !received &&
              !cancelled &&
              request.method == 'GET' &&
              hosts?.length == 1 &&
              hosts!.single == redirect.authority &&
              !request.uri.hasAuthority &&
              request.uri.path == redirect.path &&
              params['state']?.length == 1 &&
              params['state']!.single == state;
          if (!valid) {
            _reply(request, 400, 'Invalid sign-in request.').ignore();
            return;
          }
          received = true;
          final code = params['code'];
          final allowed =
              !params.containsKey('error') &&
              code != null &&
              code.length == 1 &&
              code.single.isNotEmpty;
          _reply(
            request,
            200,
            allowed
                ? 'Return to Pam Punk Studio to finish signing in.'
                : 'Sign-in was declined. You can close this tab.',
          ).whenComplete(() {
            if (!callback.isCompleted) {
              callback.complete(allowed ? code.single : null);
            }
          }).ignore();
        },
        onError: (Object _) {
          if (!callback.isCompleted) callback.complete(null);
        },
      );
      final uri = Uri.https('www.tiktok.com', '/v2/auth/authorize/', {
        'client_key': clientKey,
        'response_type': 'code',
        'scope': 'user.info.basic,video.publish',
        'redirect_uri': redirect.toString(),
        'state': state,
        // TikTok Desktop requires hex encoding, unlike an RFC 7636 client.
        'code_challenge': sha256.convert(ascii.encode(verifier)).toString(),
        'code_challenge_method': 'S256',
      });
      final code = await Future.any<String?>([
        open(uri).then((_) => callback.future),
        _cancel.future.then((_) => null),
      ]).timeout(timeout);
      if (code == null || cancelled) {
        throw const TikTokException('login_cancelled');
      }
      return {
        'code': code,
        'code_verifier': verifier,
        'redirect_uri': redirect.toString(),
      };
    } on TimeoutException {
      throw const TikTokException('login_timeout');
    } on TikTokException {
      rethrow;
    } catch (_) {
      throw const TikTokException('browser_failed');
    } finally {
      await server?.close(force: true);
    }
  }

  String _nonce() {
    final random = Random.secure();
    return base64Url.encode(List.generate(48, (_) => random.nextInt(256)));
  }

  Future<void> _reply(HttpRequest request, int status, String message) async {
    final response = request.response;
    response
      ..persistentConnection = false
      ..statusCode = status;
    response.headers
      ..contentType = ContentType.text
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('Content-Security-Policy', "default-src 'none'");
    response.write(message);
    await response.close();
  }
}
