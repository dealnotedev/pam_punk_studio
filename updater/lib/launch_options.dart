import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

final class LaunchOptions {
  const LaunchOptions({required this.directory, required this.themeMode});

  final String directory;
  final ThemeMode themeMode;

  factory LaunchOptions.parse(List<String> arguments, String executable) {
    var directory = p.dirname(executable);
    if (p.basename(directory).toLowerCase() == 'updater') {
      directory = p.dirname(directory);
    }
    var themeMode = ThemeMode.dark;
    for (var i = 0; i + 1 < arguments.length; i++) {
      final value = arguments[i + 1];
      if (value.startsWith('--')) continue;
      switch (arguments[i]) {
        case '--install-dir':
          directory = p.normalize(p.absolute(value));
          i++;
        case '--theme':
          themeMode = value.toLowerCase() == 'light'
              ? ThemeMode.light
              : ThemeMode.dark;
          i++;
      }
    }
    return LaunchOptions(directory: directory, themeMode: themeMode);
  }
}
