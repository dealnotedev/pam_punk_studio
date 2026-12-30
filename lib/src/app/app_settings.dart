import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import '../export/discord_upload_limit.dart';
import '../export/export_speed.dart';
import '../export/frame_interpolation.dart';
import 'preview_quality.dart';

/// Loads the saved settings once and owns their values for the session.
final class AppSettings {
  AppSettings.inMemory() : this._(true);

  AppSettings._(this._foldersReady) : _choicesReady = _foldersReady;

  static const _exportSpeedKey = 'export_speed';
  static const _discordUploadLimitKey = 'discord_upload_limit';
  static const _frameInterpolationKey = 'frame_interpolation';
  static const _previewQualityKey = 'preview_quality';
  static const _themeModeKey = 'theme_mode';
  static const _recentEmojiKey = 'recent_emoji';
  static const _recordingFoldersKey = 'recording_folders';
  static const _hiddenFoldersKey = 'hidden_recording_folders';

  static Future<AppSettings> load() async {
    final settings = AppSettings._(false);
    await settings.retryLoad();
    return settings;
  }

  SharedPreferencesAsync? _preferences;
  final _exportSpeed = ValueNotifier(ExportSpeed.fast);
  final _discordUploadLimit = ValueNotifier(DiscordUploadLimit.defaultLimit);
  final _frameInterpolation = ValueNotifier(FrameInterpolation.repeat);
  final _previewQuality = ValueNotifier(PreviewQuality.auto);
  final _themeMode = ValueNotifier(ThemeMode.system);
  final _chosenBeforeLoad = <String>{};
  List<String> _recentEmoji = const [];
  List<String> _recordingFolders = const [];
  Set<String> _hiddenRecordingFolders = const {};
  bool _foldersReady;
  bool _choicesReady;
  Future<bool>? _reading;
  Future<void> _pendingWrite = Future.value();
  Future<void>? _restoringQuality;

  ValueListenable<ExportSpeed> get exportSpeed => _exportSpeed;
  ValueListenable<DiscordUploadLimit> get discordUploadLimit =>
      _discordUploadLimit;
  ValueListenable<FrameInterpolation> get frameInterpolation =>
      _frameInterpolation;
  ValueListenable<PreviewQuality> get previewQuality => _previewQuality;
  ValueListenable<ThemeMode> get themeMode => _themeMode;
  List<String> get recentEmoji => _recentEmoji;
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
        allowList: {
          _exportSpeedKey,
          _discordUploadLimitKey,
          _frameInterpolationKey,
          _previewQualityKey,
          _themeModeKey,
          _recentEmojiKey,
          _recordingFoldersKey,
          _hiddenFoldersKey,
        },
      );
      if (!_choicesReady) _loadChoices(values);
      final hidden = _stringList(values[_hiddenFoldersKey]);
      if (hidden == null) {
        throw const FormatException('Invalid hidden recording folders.');
      }
      _recordingFolders = List.unmodifiable(
        (_stringList(values[_recordingFoldersKey]) ?? const <String>[]).where(
          (path) => path.isNotEmpty,
        ),
      );
      _hiddenRecordingFolders = Set.unmodifiable(hidden);
      _foldersReady = true;

      final sessionEmoji = _recentEmoji;
      _recentEmoji = _recent([
        ...sessionEmoji,
        ...?_stringList(values[_recentEmojiKey]),
      ]);
      if (sessionEmoji.isNotEmpty) {
        unawaited(
          _saveRecentEmoji(_recentEmoji).catchError((Object error) {
            debugPrint('Could not save $_recentEmojiKey: $error');
          }),
        );
      }

      return true;
    } catch (error) {
      debugPrint('Could not load settings: $error');
      return false;
    }
  }

  // A broken folder list must still protect the gallery, but cannot invalidate
  // independent choices or restore an old value on a later folder rescan.
  void _loadChoices(Map<String, Object?> values) {
    _choicesReady = true;
    void loadChoice<T extends Enum>(
      String key,
      ValueNotifier<T> choice,
      Map<String, T> options,
    ) {
      if (_chosenBeforeLoad.remove(key)) {
        final save = _saveChoice(key, choice.value);
        if (key == _previewQualityKey) _restoringQuality = save;
        unawaited(
          save.catchError((Object error) {
            debugPrint('Could not save $key: $error');
          }),
        );
      } else {
        choice.value = options[values[key]] ?? choice.value;
      }
    }

    loadChoice(_exportSpeedKey, _exportSpeed, ExportSpeed.values.asNameMap());
    loadChoice(
      _discordUploadLimitKey,
      _discordUploadLimit,
      DiscordUploadLimit.values.asNameMap(),
    );
    loadChoice(_frameInterpolationKey, _frameInterpolation, {
      ...FrameInterpolation.values.asNameMap(),
      // The original RIFE option used a single pass.
      'rife': FrameInterpolation.rifeBalanced,
    });
    loadChoice(
      _previewQualityKey,
      _previewQuality,
      PreviewQuality.values.asNameMap(),
    );
    loadChoice(_themeModeKey, _themeMode, ThemeMode.values.asNameMap());
  }

  static List<String>? _stringList(Object? value) {
    if (value == null) return const [];
    if (value is List && value.every((item) => item is String)) {
      return value.cast<String>();
    }
    return null;
  }

  Future<void> setExportSpeed(ExportSpeed speed) =>
      _setChoice(_exportSpeedKey, _exportSpeed, speed);

  Future<void> setDiscordUploadLimit(DiscordUploadLimit value) =>
      _setChoice(_discordUploadLimitKey, _discordUploadLimit, value);

  Future<void> setFrameInterpolation(FrameInterpolation value) =>
      _setChoice(_frameInterpolationKey, _frameInterpolation, value);

  Future<void> setPreviewQuality(PreviewQuality quality) async {
    final deferred = !_choicesReady;
    await _setChoice(_previewQualityKey, _previewQuality, quality);
    if (!deferred) return;
    // Keep the session choice visible while recovery reads the stored value.
    // The load already queues the latest choice, so never write it twice.
    await retryLoad();
    if (!_choicesReady) {
      throw StateError('Could not load preview quality preferences.');
    }
    await _restoringQuality;
  }

  Future<void> setThemeMode(ThemeMode mode) =>
      _setChoice(_themeModeKey, _themeMode, mode);

  static List<String> _recent(Iterable<String> values) =>
      List.unmodifiable(values.where((v) => v.isNotEmpty).toSet().take(8));

  Future<void> recordEmoji(String value) {
    _recentEmoji = _recent([value, ..._recentEmoji]);
    return _foldersReady ? _saveRecentEmoji(_recentEmoji) : Future.value();
  }

  Future<void> _saveRecentEmoji(List<String> saved) => _write(() async {
    await _preferences?.setStringList(_recentEmojiKey, saved);
  });

  /// Applies the choice immediately and saves it in order with other changes.
  Future<void> _setChoice<T extends Enum>(
    String key,
    ValueNotifier<T> choice,
    T value,
  ) {
    if (!_choicesReady) {
      _chosenBeforeLoad.add(key);
      choice.value = value;
      return Future.value();
    }

    final saved = _saveChoice(key, value);
    choice.value = value;
    return saved;
  }

  Future<void> _saveChoice(String key, Enum value) => _write(() async {
    await _preferences?.setString(key, value.name);
  }, requiresFolders: false);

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

  Future<void> _write(
    Future<void> Function() save, {
    bool requiresFolders = true,
  }) {
    if (requiresFolders && !_foldersReady) {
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
}
