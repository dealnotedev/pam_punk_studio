import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:pam_punk_studio/src/app/app_settings.dart';
import 'package:pam_punk_studio/src/app/preview_quality.dart';
import 'package:pam_punk_studio/src/export/discord_upload_limit.dart';
import 'package:pam_punk_studio/src/export/export_speed.dart';
import 'package:pam_punk_studio/src/export/frame_interpolation.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

void main() {
  test(
    'a deferred quality write failure reaches the caller and can be retried',
    () async {
      final preferences = _Preferences({})..failRead = true;
      _usePreferences(preferences);
      final settings = await AppSettings.load();
      preferences.failRead = false;
      preferences.allowSpeedWrite.complete();
      preferences.failWrite = true;
      await expectLater(
        settings.setPreviewQuality(PreviewQuality.ultra),
        throwsStateError,
      );
      expect(settings.previewQuality.value, PreviewQuality.ultra);
      preferences.failWrite = false;
      await settings.setPreviewQuality(settings.previewQuality.value);
      expect(
        (await AppSettings.load()).previewQuality.value,
        PreviewQuality.ultra,
      );
    },
  );

  test(
    'a malformed folder list does not suppress preview preferences',
    () async {
      final preferences = _Preferences({
        'preview_quality': 'high',
        'hidden_recording_folders': 'invalid',
      });
      _usePreferences(preferences);
      final settings = await AppSettings.load();
      expect(settings.foldersReady, isFalse);
      expect(settings.previewQuality.value, PreviewQuality.high);
      preferences.allowSpeedWrite.complete();
      await settings.setPreviewQuality(PreviewQuality.original);
      expect(preferences.writes, ['preview_quality']);
      final restored = await AppSettings.load();
      expect(restored.foldersReady, isFalse);
      expect(restored.previewQuality.value, PreviewQuality.original);
      await expectLater(
        restored.setHiddenRecordingFolders({'new'}),
        throwsStateError,
      );
    },
  );

  test('Discord upload limits persist independently of export speed', () async {
    _usePreferences(InMemorySharedPreferencesAsync.empty());
    final settings = await AppSettings.load();
    expect(settings.discordUploadLimit.value, DiscordUploadLimit.mb20);
    await settings.setExportSpeed(ExportSpeed.quality);
    for (final limit in DiscordUploadLimit.values) {
      final saved = settings.setDiscordUploadLimit(limit);
      expect(settings.discordUploadLimit.value, limit);
      await saved;
      final restored = await AppSettings.load();
      expect(restored.discordUploadLimit.value, limit);
      expect(restored.exportSpeed.value, ExportSpeed.quality);
    }
  });

  test('an unknown Discord upload limit falls back to 20 MB', () async {
    _usePreferences(_Preferences({'discord_upload_limit': 'unknown'}));
    final settings = await AppSettings.load();
    expect(settings.discordUploadLimit.value, DiscordUploadLimit.mb20);
  });

  test(
    'frame generation is opt-in and persists independently of speed',
    () async {
      _usePreferences(InMemorySharedPreferencesAsync.empty());
      final settings = await AppSettings.load();
      expect(settings.frameInterpolation.value, FrameInterpolation.repeat);
      for (final mode in FrameInterpolation.values) {
        await settings.setFrameInterpolation(mode);
        final restored = await AppSettings.load();
        expect(restored.frameInterpolation.value, mode);
        expect(restored.exportSpeed.value, ExportSpeed.fast);
        expect(restored.previewQuality.value, PreviewQuality.auto);
      }
    },
  );

  for (final (stored, expected) in [
    ('rife', FrameInterpolation.rifeBalanced),
    ('ffmpeg', FrameInterpolation.repeat),
    ('opticalFlow', FrameInterpolation.repeat),
    ('unknown', FrameInterpolation.repeat),
  ]) {
    test('the previous $stored setting restores as ${expected.name}', () async {
      _usePreferences(_Preferences({'frame_interpolation': stored}));
      final settings = await AppSettings.load();
      expect(settings.frameInterpolation.value, expected);
    });
  }

  test(
    'preview quality is immediate, persistent and independent of export speed',
    () async {
      _usePreferences(InMemorySharedPreferencesAsync.empty());
      final settings = await AppSettings.load();
      expect(settings.previewQuality.value, PreviewQuality.auto);
      await settings.setExportSpeed(ExportSpeed.quality);
      final writes = [
        for (final choice in PreviewQuality.values)
          settings.setPreviewQuality(choice),
      ];
      expect(settings.previewQuality.value, PreviewQuality.original);
      await Future.wait(writes);
      final restored = await AppSettings.load();
      expect(restored.previewQuality.value, PreviewQuality.original);
      expect(restored.exportSpeed.value, ExportSpeed.quality);
      await restored.setPreviewQuality(PreviewQuality.auto);
      expect(
        (await AppSettings.load()).previewQuality.value,
        PreviewQuality.auto,
      );
    },
  );

  test(
    'an unknown quality uses Auto and a load retry retains a newer choice',
    () async {
      final preferences = _Preferences({'preview_quality': 'unknown'});
      _usePreferences(preferences);
      expect(
        (await AppSettings.load()).previewQuality.value,
        PreviewQuality.auto,
      );
      preferences.failRead = true;
      final settings = await AppSettings.load();
      await expectLater(
        settings.setPreviewQuality(PreviewQuality.high),
        throwsStateError,
      );
      expect(settings.previewQuality.value, PreviewQuality.high);
      preferences.failRead = false;
      preferences.allowSpeedWrite.complete();
      expect(await settings.retryLoad(), isTrue);
      await settings.pendingWrite;
      expect(
        (await AppSettings.load()).previewQuality.value,
        PreviewQuality.high,
      );
    },
  );

  test(
    'a failed preferences read leaves quality retryable without restarting',
    () async {
      final preferences = _Preferences({'preview_quality': 'performance'})
        ..failRead = true;
      _usePreferences(preferences);
      final settings = await AppSettings.load();
      await expectLater(
        settings.setPreviewQuality(PreviewQuality.original),
        throwsStateError,
      );
      expect(settings.previewQuality.value, PreviewQuality.original);
      expect(preferences.writes, isEmpty);
      preferences.failRead = false;
      preferences.allowSpeedWrite.complete();
      await settings.setPreviewQuality(settings.previewQuality.value);
      expect(preferences.writes, ['preview_quality']);
      expect(
        (await AppSettings.load()).previewQuality.value,
        PreviewQuality.original,
      );
    },
  );

  test(
    'the last eight distinct emoji survive a restart in recency order',
    () async {
      _usePreferences(InMemorySharedPreferencesAsync.empty());
      final settings = await AppSettings.load();
      expect(settings.recentEmoji, isEmpty);

      final writes = [
        for (final emoji in [
          '🔥',
          '🎮',
          '🎯',
          '🏁',
          '⚡',
          '👏',
          '🎬',
          '🫶🏽',
          '❤️‍🔥',
          '🎮',
        ])
          settings.recordEmoji(emoji),
      ];
      const expected = ['🎮', '❤️‍🔥', '🫶🏽', '🎬', '👏', '⚡', '🏁', '🎯'];
      expect(settings.recentEmoji, expected);
      await Future.wait(writes);
      expect((await AppSettings.load()).recentEmoji, expected);
    },
  );

  test('retrying a load merges new emoji with the previous session', () async {
    final preferences = _Preferences({});
    _usePreferences(preferences);
    final previous = await AppSettings.load();
    await previous.recordEmoji('🦊');
    await previous.recordEmoji('🏆');
    preferences.failRead = true;
    final settings = await AppSettings.load();
    await settings.recordEmoji('🦊');
    await settings.recordEmoji('🎮');
    expect(settings.recentEmoji, ['🎮', '🦊']);

    preferences.failRead = false;
    expect(await settings.retryLoad(), isTrue);
    expect(settings.recentEmoji, ['🎮', '🦊', '🏆']);
    await settings.pendingWrite;
    expect((await AppSettings.load()).recentEmoji, ['🎮', '🦊', '🏆']);
  });

  test('theme follows the system until a saved choice overrides it', () async {
    _usePreferences(InMemorySharedPreferencesAsync.empty());
    final settings = await AppSettings.load();
    expect(settings.themeMode.value, ThemeMode.system);

    final saved = settings.setThemeMode(ThemeMode.light);
    expect(settings.themeMode.value, ThemeMode.light);
    await saved;
    final restarted = await AppSettings.load();
    expect(restarted.themeMode.value, ThemeMode.light);
    await restarted.setThemeMode(ThemeMode.system);
    expect((await AppSettings.load()).themeMode.value, ThemeMode.system);
  });

  test(
    'loads settings once and serializes changes across preferences',
    () async {
      final preferences = _Preferences({
        'export_speed': 'quality',
        'recording_folders': ['Added'],
        'hidden_recording_folders': ['Hidden'],
      });
      _usePreferences(preferences);

      final settings = await AppSettings.load();
      expect(preferences.reads, 1);
      expect(settings.exportSpeed.value, ExportSpeed.quality);
      expect(settings.recordingFolders, ['Added']);
      expect(settings.hiddenRecordingFolders, {'Hidden'});

      final speedSaved = settings.setExportSpeed(ExportSpeed.fast);
      final foldersSaved = settings.setHiddenRecordingFolders({'Other'});
      expect(settings.exportSpeed.value, ExportSpeed.fast);
      await preferences.speedWriteStarted.future;
      expect(preferences.writes, ['export_speed']);
      expect(settings.hiddenRecordingFolders, {'Hidden'});

      preferences.allowSpeedWrite.complete();
      await Future.wait([speedSaved, foldersSaved, settings.pendingWrite]);
      expect(preferences.writes, ['export_speed', 'hidden_recording_folders']);
      expect(settings.hiddenRecordingFolders, {'Other'});
      expect(preferences.reads, 1);

      final restarted = await AppSettings.load();
      expect(restarted.exportSpeed.value, ExportSpeed.fast);
      expect(restarted.recordingFolders, ['Added']);
      expect(restarted.hiddenRecordingFolders, {'Other'});
    },
  );

  test(
    'retries a failed load without losing the session speed choice',
    () async {
      final preferences = _Preferences({
        'export_speed': 'fast',
        'hidden_recording_folders': ['Hidden'],
      })..failRead = true;
      _usePreferences(preferences);

      final settings = await AppSettings.load();
      expect(settings.foldersReady, isFalse);
      expect(settings.exportSpeed.value, ExportSpeed.fast);
      await settings.setExportSpeed(ExportSpeed.quality);
      expect(preferences.writes, isEmpty);

      preferences.failRead = false;
      preferences.allowSpeedWrite.complete();
      expect(await Future.wait([settings.retryLoad(), settings.retryLoad()]), [
        true,
        true,
      ]);
      await settings.pendingWrite;
      expect(preferences.reads, 2);
      expect(settings.foldersReady, isTrue);
      expect(settings.hiddenRecordingFolders, {'Hidden'});
      expect(settings.exportSpeed.value, ExportSpeed.quality);
      expect(preferences.writes, ['export_speed']);
    },
  );
}

void _usePreferences(SharedPreferencesAsyncPlatform preferences) {
  final previous = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance = preferences;
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
}

final class _Preferences extends InMemorySharedPreferencesAsync {
  _Preferences(super.data) : super.withData();

  bool failRead = false;
  bool failWrite = false;
  int reads = 0;
  final writes = <String>[];
  final speedWriteStarted = Completer<void>();
  final allowSpeedWrite = Completer<void>();

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async {
    reads++;
    if (failRead) throw StateError('Could not read preferences.');
    return super.getPreferences(parameters, options);
  }

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    writes.add(key);
    if (failWrite) throw StateError('Could not save preferences.');
    speedWriteStarted.complete();
    await allowSpeedWrite.future;
    return super.setString(key, value, options);
  }

  @override
  Future<bool> setStringList(
    String key,
    List<String> value,
    SharedPreferencesOptions options,
  ) {
    writes.add(key);
    return super.setStringList(key, value, options);
  }
}
