import 'dart:convert';
import 'dart:io';

final class ExportedVideoMissing implements Exception {
  const ExportedVideoMissing(this.path);

  final String path;
}

final class WindowsExplorerUnavailable implements Exception {
  const WindowsExplorerUnavailable();
}

class WindowsExplorer {
  WindowsExplorer._();

  static Future<void> revealFile(String path) async {
    final file = File(path).absolute;
    if (!await file.exists()) {
      throw ExportedVideoMissing(file.path);
    }
    if (!Platform.isWindows) {
      throw const WindowsExplorerUnavailable();
    }

    final windows = Platform.environment['SystemRoot'];
    final executable = windows == null
        ? 'powershell.exe'
        : '$windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    // Pass the file path through the environment to preserve special characters.
    const command = r'''
$ErrorActionPreference = 'Stop'
$explorer = Join-Path $env:SystemRoot 'explorer.exe'
Start-Process -FilePath $explorer -ArgumentList ('/select,"' + $env:PAM_PUNK_STUDIO_EXPORT_FILE + '"')
''';
    final bytes = <int>[
      for (final unit in command.codeUnits) ...[unit & 255, unit >> 8],
    ];
    final result = await Process.run(
      executable,
      [
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-EncodedCommand',
        base64Encode(bytes),
      ],
      environment: {'PAM_PUNK_STUDIO_EXPORT_FILE': file.path},
    );
    if (result.exitCode != 0) {
      throw ProcessException(
        executable,
        const [],
        result.stderr.toString().trim(),
        result.exitCode,
      );
    }
  }
}
