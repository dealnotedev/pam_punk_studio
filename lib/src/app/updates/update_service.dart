import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

const _repository = 'dealnotedev/pam_punk_studio';
const _timeout = Duration(seconds: 10);
const _maxArchiveSize = 512 * 1024 * 1024;
final _versionPattern = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$');
final _digestPattern = RegExp(r'^sha256:[a-fA-F0-9]{64}$');

final class UpdateService {
  const UpdateService({Future<Object?> Function()? fetchRelease})
    : _fetchRelease = fetchRelease ?? _fetchLatestRelease;

  static const _channel = MethodChannel('pam_punk_studio/update');
  final Future<Object?> Function() _fetchRelease;

  Future<String?> check() async {
    try {
      final installedVersion = await _channel.invokeMethod<String>(
        'getAppVersion',
      );
      final installed = _parseVersion(installedVersion);
      if (installed == null) return null;

      final response = await _fetchRelease();
      if (response is! Map ||
          response['draft'] == true ||
          response['prerelease'] == true) {
        return null;
      }
      final tag = response['tag_name'];
      final latest = _parseVersion(tag);
      if (latest == null || !_isNewer(latest, installed)) return null;
      final assets = response['assets'];
      return assets is List && assets.any(_isUpdateAsset)
          ? tag as String
          : null;
    } catch (_) {
      // A background update check must never interrupt app startup.
      return null;
    }
  }

  Future<void> open({required String theme}) =>
      _channel.invokeMethod<void>('openUpdater', {'theme': theme});

  static List<int>? _parseVersion(Object? value) {
    if (value is! String) return null;
    final match = _versionPattern.firstMatch(value.trim());
    return match == null
        ? null
        : [for (var part = 1; part <= 4; part++) int.parse(match[part] ?? '0')];
  }

  static bool _isNewer(List<int> latest, List<int> installed) {
    for (var part = 0; part < latest.length; part++) {
      if (latest[part] != installed[part]) {
        return latest[part] > installed[part];
      }
    }
    return false;
  }

  static bool _isUpdateAsset(Object? asset) {
    if (asset is! Map || asset['name'] != 'update.zip') return false;
    final size = asset['size'];
    final digest = asset['digest'];
    final url = asset['browser_download_url'];
    if (size is! int ||
        size <= 0 ||
        size > _maxArchiveSize ||
        digest is! String ||
        !_digestPattern.hasMatch(digest) ||
        url is! String) {
      return false;
    }
    final download = Uri.tryParse(url);
    return download != null &&
        download.scheme == 'https' &&
        download.host == 'github.com' &&
        download.port == 443 &&
        download.userInfo.isEmpty &&
        download.path.startsWith('/$_repository/releases/download/') &&
        download.pathSegments.last == 'update.zip';
  }

  static Future<Object?> _fetchLatestRelease() async {
    final client = HttpClient();
    try {
      return await (() async {
        final request = await client.getUrl(
          Uri.https('api.github.com', '/repos/$_repository/releases/latest'),
        );
        request.headers
          ..set(HttpHeaders.userAgentHeader, 'PamPunkStudio')
          ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
          ..set('X-GitHub-Api-Version', '2022-11-28');
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) return null;
        return jsonDecode(await utf8.decoder.bind(response).join());
      })().timeout(_timeout);
    } finally {
      client.close(force: true);
    }
  }
}
