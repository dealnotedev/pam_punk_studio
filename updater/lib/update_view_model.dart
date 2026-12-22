import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'core/app_version.dart';
import 'core/installation.dart';
import 'core/release_client.dart';
import 'core/update_failure.dart';
import 'core/update_package.dart';
import 'platform/updater_host.dart';

void _recover(Installation installation) => installation.recover();
void _prepare(Installation installation) => installation.prepare();
void _clean(Installation installation) => installation.cleanWork();
void _apply((Installation, Set<String>) input) => input.$1.apply(input.$2);
Set<String> _extract(Installation installation) =>
    extractPackage(installation.archive, installation.stage);

enum UpdatePhase {
  checking,
  current,
  available,
  downloading,
  verifying,
  stopping,
  installing,
  recovering,
  done,
  opening,
  error,
}

final class UpdateState {
  const UpdateState({
    required this.phase,
    this.installedVersion,
    this.release,
    this.error,
    this.rejectedPath,
  });

  final UpdatePhase phase;
  final AppVersion? installedVersion;
  final Release? release;
  final UpdateIssue? error;
  final String? rejectedPath;

  bool get busy => switch (phase) {
    UpdatePhase.available ||
    UpdatePhase.current ||
    UpdatePhase.done ||
    UpdatePhase.error => false,
    _ => true,
  };

  int get releaseComparison =>
      installedVersion!.matchesRelease(release!.version)
      ? 0
      : release!.version.compareTo(installedVersion!);
}

final class DownloadProgress {
  const DownloadProgress({this.received = 0, this.total = 0});

  final int received;
  final int total;
  double? get fraction => total > 0 ? (received / total).clamp(0, 1) : null;
}

final class UpdateViewModel {
  UpdateViewModel({
    required this.directory,
    required this.host,
    ReleaseClient? client,
  }) : client = client ?? ReleaseClient() {
    unawaited(_check());
  }

  final String directory;
  final UpdaterHost host;
  final ReleaseClient client;
  final _state = ValueNotifier(const UpdateState(phase: UpdatePhase.checking));
  final _download = ValueNotifier(const DownloadProgress());
  late Installation _installation;
  AppVersion? _version;
  Release? _release;
  CancelToken _cancellation = CancelToken();
  bool _disposed = false;

  ValueListenable<UpdateState> get state => _state;
  ValueListenable<DownloadProgress> get download => _download;

  Future<void> _check() async {
    _release = null;
    _cancellation = CancelToken();
    _status(UpdatePhase.checking);
    try {
      await host.initialize(directory);
      if (_disposed) return;
      _installation = await compute(Installation.new, directory);
      if (_disposed) return;
      if (_installation.needsRecovery) {
        await _withInstallLock(() async {
          _status(UpdatePhase.recovering);
          await host.stopStudio();
          await compute(_recover, _installation);
        });
      }
      _version = await host.readVersion();
      _status(UpdatePhase.checking);
      if (_disposed) return;
      _release = await client.latest(_cancellation);
      if (_release case final release? when release.download != null) {
        release.validatePackage();
        _status(UpdatePhase.available);
      } else {
        _status(UpdatePhase.current);
      }
    } catch (error) {
      _error(error);
    }
  }

  Future<void> activate() async {
    if (_disposed || state.value.busy) return;
    switch (state.value.phase) {
      case UpdatePhase.available:
        await _install(_installation, _release!);
      case UpdatePhase.current || UpdatePhase.done:
        await _openApp();
      case UpdatePhase.error:
        if (state.value.error == UpdateIssue.startStudio) {
          await _openApp();
        } else {
          await _check();
        }
      default:
        break;
    }
  }

  Future<void> _openApp() async {
    _status(UpdatePhase.opening);
    try {
      await host.startStudio();
      if (!_disposed) await host.close();
    } catch (error) {
      _error(error);
    }
  }

  Future<void> _install(Installation installation, Release target) async {
    final cancellation = _cancellation = CancelToken();
    _download.value = const DownloadProgress();
    _status(UpdatePhase.downloading);
    Object? failure;
    try {
      await compute(_prepare, installation);
      if (_disposed) return;
      await client.download(target, installation.archive, cancellation, (
        received,
        total,
      ) {
        if (!_disposed) {
          _download.value = DownloadProgress(received: received, total: total);
        }
      });
      if (_disposed) return;
      _status(UpdatePhase.verifying);
      final packageRoots = await compute(_extract, installation);
      if (_disposed) return;
      final staged = await host.readVersion(staged: true);
      if (_disposed) return;
      if (!staged.matchesRelease(target.version)) {
        throw const UpdateFailure(UpdateIssue.versionMismatch);
      }
      await _withInstallLock(() async {
        _status(UpdatePhase.stopping);
        await host.stopStudio();
        _status(UpdatePhase.installing);
        await compute(_apply, (installation, packageRoots));
      });
      _version = staged;
    } catch (error) {
      failure = error;
    } finally {
      try {
        await compute(_clean, installation);
      } catch (error) {
        failure ??= error;
      }
    }
    if (failure != null) {
      _error(failure);
    } else {
      _status(UpdatePhase.done);
    }
  }

  Future<void> _withInstallLock(Future<void> Function() operation) async {
    if (!await host.beginInstall()) {
      throw const UpdateFailure(UpdateIssue.updateBusy);
    }
    try {
      if (!_disposed) await operation();
    } finally {
      await host.endInstall();
    }
  }

  void cancel() {
    if (!_disposed && state.value.phase == UpdatePhase.downloading) {
      _cancellation.cancel('User cancelled the download');
    }
  }

  void _status(UpdatePhase phase, {UpdateIssue? error, String? rejectedPath}) {
    if (_disposed) return;
    _state.value = UpdateState(
      phase: phase,
      installedVersion: _version,
      release: _release,
      error: error,
      rejectedPath: rejectedPath,
    );
  }

  void _error(Object error) => _status(
    UpdatePhase.error,
    rejectedPath: error is UpdateFailure ? error.rejectedPath : null,
    error: switch (error) {
      UpdateFailure(:final issue) => issue,
      UpdateFileFailure(:final issue) => issue,
      DioException(:final type) when type == DioExceptionType.cancel =>
        UpdateIssue.cancelled,
      DioException() || HttpException() => UpdateIssue.network,
      FileSystemException() => UpdateIssue.fileSystem,
      FormatException() => UpdateIssue.invalidPackage,
      _ => UpdateIssue.unexpected,
    },
  );

  void dispose() {
    _disposed = true;
    _cancellation.cancel();
    client.close();
    _state.dispose();
    _download.dispose();
  }
}
