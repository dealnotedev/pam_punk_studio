import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../export/export_speed.dart';

/// Loads the saved settings once and owns their values for the session.
final class AppSettings {
  AppSettings.inMemory() : this._(true);

  AppSettings._(this._foldersReady);

  static const _exportSpeedKey = 'export_speed';
  static const _recordingFoldersKey = 'recording_folders';
  static const _hiddenFoldersKey = 'hidden_recording_folders';

  static Future<AppSettings> load() async {
    final settings = AppSettings._(false);
    await settings.retryLoad();
    return settings;
  }

  SharedPreferencesAsync? _preferences;
  final _exportSpeed = ValueNotifier(ExportSpeed.fast);
  List<String> _recordingFolders = const [];
  Set<String> _hiddenRecordingFolders = const {};
  bool _foldersReady;
  bool _exportSpeedChosenBeforeLoad = false;
  Future<bool>? _reading;
  Future<void> _pendingWrite = Future.value();

  ValueListenable<ExportSpeed> get exportSpeed => _exportSpeed;
  List<String> get recordingFolders => _recordingFolders;
  Set<String> get hiddenRecordingFolders => _hiddenRecordingFolders;
  bool get foldersReady => _foldersReady;

  Future<void> get pendingWrite async {
    await _reading;
    await _pendingWrite;
  }

  /// Retries a failed load. After success callers use the in-memory values.
  Future<bool> retryLoad() {
    if (_foldersReady) return Future.value(true);
    return _reading ??= _load().whenComplete(() {
      _reading = null;
    });
  }

  Future<bool> _load() async {
    try {
      final preferences = _preferences ??= SharedPreferencesAsync();
      final values = await preferences.getAll(
        allowList: {_exportSpeedKey, _recordingFoldersKey, _hiddenFoldersKey},
      );
      final hidden = _paths(values[_hiddenFoldersKey]);
      if (hidden == null) {
        throw const FormatException('Invalid hidden recording folders.');
      }
      _recordingFolders = List.unmodifiable(
        (_paths(values[_recordingFoldersKey]) ?? const <String>[]).where(
          (path) => path.isNotEmpty,
        ),
      );
      _hiddenRecordingFolders = Set.unmodifiable(hidden);
      _foldersReady = true;

      if (_exportSpeedChosenBeforeLoad) {
        _exportSpeedChosenBeforeLoad = false;
        unawaited(_saveExportSpeed(_exportSpeed.value).catchError(_logError));
      } else {
        _exportSpeed.value =
            ExportSpeed.values.asNameMap()[values[_exportSpeedKey]] ??
            ExportSpeed.fast;
      }
      return true;
    } catch (error) {
      debugPrint('Could not load settings: $error');
      return false;
    }
  }

  static List<String>? _paths(Object? value) {
    if (value == null) return const [];
    if (value is List && value.every((path) => path is String)) {
      return value.cast<String>();
    }
    return null;
  }

  /// Applies the choice immediately and saves it in order with other changes.
  Future<void> setExportSpeed(ExportSpeed speed) {
    if (!_foldersReady) {
      _exportSpeedChosenBeforeLoad = true;
      _exportSpeed.value = speed;
      return Future.value();
    }

    final saved = _saveExportSpeed(speed);
    _exportSpeed.value = speed;
    return saved;
  }

  Future<void> _saveExportSpeed(ExportSpeed speed) => _write(() async {
    await _preferences?.setString(_exportSpeedKey, speed.name);
  });

  Future<void> setRecordingFolders(List<String> folders) {
    final saved = List<String>.unmodifiable(folders);
    return _write(() async {
      await _preferences?.setStringList(_recordingFoldersKey, saved);
      _recordingFolders = saved;
    });
  }

  Future<void> setHiddenRecordingFolders(Set<String> folders) {
    final saved = Set<String>.unmodifiable(folders);
    return _write(() async {
      await _preferences?.setStringList(_hiddenFoldersKey, saved.toList());
      _hiddenRecordingFolders = saved;
    });
  }

  Future<void> _write(Future<void> Function() save) {
    if (!_foldersReady) {
      return Future.error(
        StateError('Recording folder settings are not loaded.'),
      );
    }
    final writing = _pendingWrite.then((_) => save());
    _pendingWrite = writing.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return writing;
  }

  static void _logError(Object error) {
    debugPrint('Could not save the export speed: $error');
  }
}
