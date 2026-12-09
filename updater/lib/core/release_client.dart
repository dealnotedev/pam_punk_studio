import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'app_version.dart';
import 'update_failure.dart';

final class Release {
  const Release({
    required this.version,
    required this.notes,
    this.download,
    this.size = 0,
    this.digest,
  });
  final AppVersion version;
  final String notes;
  final Uri? download;
  final int size;
  final String? digest;

  void validatePackage() {
    if (download == null) {
      throw const UpdateFailure(UpdateIssue.packageUnavailable);
    }
    if (size <= 0 ||
        size > ReleaseClient.maxArchiveSize ||
        !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest ?? '')) {
      throw const UpdateFailure(UpdateIssue.invalidMetadata);
    }
  }

  factory Release.fromJson(Map<String, dynamic> json) {
    Uri? download;
    var size = 0;
    String? digest;
    for (final asset in (json['assets'] as List?) ?? const []) {
      if (asset is! Map || asset['name'] != 'update.zip') continue;
      final url = asset['browser_download_url'];
      download = url is String ? Uri.tryParse(url) : null;
      if (download == null ||
          download.scheme != 'https' ||
          download.host != 'github.com' ||
          download.port != 443 ||
          download.userInfo.isNotEmpty ||
          !download.path.startsWith(
            '/${ReleaseClient.repository}/releases/download/',
          ) ||
          download.pathSegments.last != 'update.zip') {
        throw const UpdateFailure(UpdateIssue.invalidUrl);
      }
      final assetSize = asset['size'];
      final assetDigest = asset['digest'];
      size = assetSize is int ? assetSize : 0;
      digest = assetDigest is String ? assetDigest : null;
      break;
    }
    return Release(
      version: AppVersion.parse(json['tag_name']?.toString() ?? ''),
      notes: json['body'] as String? ?? '',
      download: download,
      size: size,
      digest: digest,
    );
  }
}

final class ReleaseClient {
  ReleaseClient({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 25),
              receiveTimeout: const Duration(seconds: 45),
              headers: {
                'User-Agent': 'PamPunkStudio-Updater/1.0',
                'X-GitHub-Api-Version': '2022-11-28',
              },
            ),
          );
  static const repository = 'dealnotedev/pam_punk_studio';
  static const maxArchiveSize = 512 * 1024 * 1024;
  final Dio _dio;

  Future<Release?> latest(CancelToken cancellation) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$repository/releases/latest',
        cancelToken: cancellation,
      );
      final json = response.data;
      if (json == null || json['draft'] == true || json['prerelease'] == true) {
        return null;
      }
      return Release.fromJson(json);
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) return null;
      if ([403, 429].contains(error.response?.statusCode)) {
        throw const UpdateFailure(UpdateIssue.rateLimited);
      }
      rethrow;
    }
  }

  Future<void> download(
    Release release,
    String destination,
    CancelToken cancellation,
    void Function(int received, int total) onProgress,
  ) async {
    release.validatePackage();
    final response = await _dio.get<ResponseBody>(
      release.download!.toString(),
      options: Options(responseType: ResponseType.stream),
      cancelToken: cancellation,
    );
    final output = await File(destination).open(mode: FileMode.writeOnly);
    var received = 0;
    try {
      await for (final bytes in response.data!.stream) {
        if (cancellation.isCancelled) throw cancellation.cancelError!;
        received += bytes.length;
        if (received > release.size) {
          throw const UpdateFailure(UpdateIssue.downloadSizeMismatch);
        }
        await output.writeFrom(bytes);
        onProgress(received, release.size);
      }
      await output.flush();
    } finally {
      await output.close();
    }
    if (cancellation.isCancelled) throw cancellation.cancelError!;
    if (received != release.size) {
      throw const UpdateFailure(UpdateIssue.downloadSizeMismatch);
    }
    final digest = await sha256.bind(File(destination).openRead()).first;
    if (cancellation.isCancelled) throw cancellation.cancelError!;
    if (digest.toString() != release.digest!.substring(7).toLowerCase()) {
      throw const UpdateFailure(UpdateIssue.checksumMismatch);
    }
  }

  void close() => _dio.close(force: true);
}
