import 'package:flutter/services.dart';

import '../core/app_version.dart';
import '../core/update_failure.dart';

abstract interface class UpdaterHost {
  Future<void> initialize(String directory);
  Future<AppVersion> readVersion({bool staged = false});
  Future<bool> beginInstall();
  Future<void> endInstall();
  Future<void> stopStudio();
  Future<void> startStudio();
  Future<void> close();
}

final class WindowsUpdaterHost implements UpdaterHost {
  WindowsUpdaterHost({required this.title, required this.dark});

  final String title;
  final bool dark;
  static const _channel = MethodChannel('updater/host');

  @override
  Future<void> initialize(String directory) => _channel.invokeMethod<void>(
    'initialize',
    {'directory': directory, 'title': title, 'dark': dark},
  );

  @override
  Future<AppVersion> readVersion({bool staged = false}) async {
    try {
      final version = await _channel.invokeMethod<String>('readVersion', {
        'staged': staged,
      });
      return AppVersion.parse(version ?? '');
    } on PlatformException {
      throw UpdateFailure(
        staged ? UpdateIssue.invalidPackage : UpdateIssue.invalidInstallation,
      );
    }
  }

  @override
  Future<bool> beginInstall() async =>
      await _channel.invokeMethod<bool>('beginInstall') ?? false;

  @override
  Future<void> endInstall() => _channel.invokeMethod<void>('endInstall');

  @override
  Future<void> startStudio() async {
    try {
      await _channel.invokeMethod<void>('startStudio');
    } on PlatformException {
      throw const UpdateFailure(UpdateIssue.startStudio);
    }
  }

  @override
  Future<void> close() => _channel.invokeMethod<void>('close');

  @override
  Future<void> stopStudio() async {
    try {
      await _channel.invokeMethod<void>('terminateStudio');
      final wait = Stopwatch()..start();
      while (await _channel.invokeMethod<bool>('isStudioRunning') == true) {
        if (wait.elapsed > const Duration(seconds: 12)) {
          throw const UpdateFailure(UpdateIssue.closeStudio);
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    } on PlatformException {
      throw const UpdateFailure(UpdateIssue.closeStudio);
    }
  }
}
