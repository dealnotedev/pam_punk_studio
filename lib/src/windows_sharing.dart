import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

class DiscordHandoff {
  const DiscordHandoff({required this.openedDiscord, required this.copiedFile});

  final bool openedDiscord;
  final bool copiedFile;
}

final class ExportedVideoMissing implements Exception {
  const ExportedVideoMissing(this.path);

  final String path;
}

final class WindowsSharingUnavailable implements Exception {
  const WindowsSharingUnavailable();
}

class WindowsSharing {
  WindowsSharing._();

  static const _explorerVerb = r'''
$registry = [Microsoft.Win32.Registry]::CurrentUser
$verbPath = 'Software\Classes\SystemFileAssociations\video\shell\LinaVideoConverter.SendViaDiscord'
$commandPath = $verbPath + '\command'
$commandLine = '"' + $env:LINA_EXPLORER_EXE + '" --send-via-discord "%1"'

switch ($env:LINA_EXPLORER_ACTION) {
    'read' {
        $command = $registry.OpenSubKey($commandPath)
        if ($null -eq $command) { 'false'; break }
        try {
            if ($command.GetValue('') -eq $commandLine) { 'true' } else { 'false' }
        } finally {
            $command.Dispose()
        }
    }
    'enable' {
        $verb = $registry.CreateSubKey($verbPath)
        try {
            $command = $verb.CreateSubKey('command')
            try { $command.SetValue('', $commandLine) } finally { $command.Dispose() }
            $verb.SetValue('MUIVerb', $env:LINA_EXPLORER_LABEL)
            $verb.SetValue('MultiSelectModel', 'Single')
            $verb.SetValue('Icon', '"' + $env:LINA_EXPLORER_EXE + '",0')
        } finally {
            $verb.Dispose()
        }
    }
    'disable' {
        $registry.DeleteSubKeyTree($verbPath, $false)
    }
}
''';

  // The application passes paths as data through the environment, so file
  // names never form part of a PowerShell script or an interpolated command.
  static Future<bool> contextMenuEnabled() async {
    if (!Platform.isWindows) return false;
    final response = await _explorerAction('read');
    return response == 'true';
  }

  static Future<void> setContextMenuEnabled(
    bool enabled, {
    required String label,
  }) async {
    await _explorerAction(enabled ? 'enable' : 'disable', label: label);
    final notify = DynamicLibrary.open('shell32.dll')
        .lookupFunction<
          Void Function(Int32, Uint32, Pointer<Void>, Pointer<Void>),
          void Function(int, int, Pointer<Void>, Pointer<Void>)
        >('SHChangeNotify');
    notify(0x08000000, 0, nullptr, nullptr); // SHCNE_ASSOCCHANGED, SHCNF_IDLIST
  }

  static Future<String> _explorerAction(String action, {String? label}) {
    return _runPowerShell(_explorerVerb, {
      'LINA_EXPLORER_ACTION': action,
      'LINA_EXPLORER_EXE': Platform.resolvedExecutable,
      'LINA_EXPLORER_LABEL': ?label,
    });
  }

  static Future<DiscordHandoff> prepareDiscordShare(String path) async {
    final file = await _existingFile(path);
    final response = await _runPowerShell(_discordHandoff, {
      'LINA_SHARE_FILE': file.path,
    });
    final result = jsonDecode(response) as Map<String, dynamic>;
    return DiscordHandoff(
      openedDiscord: result['openedDiscord'] == true,
      copiedFile: result['copiedFile'] == true,
    );
  }

  static const _discordHandoff = r'''
$copied = $false
try {
    Add-Type -AssemblyName System.Windows.Forms
    $files = New-Object System.Collections.Specialized.StringCollection
    [void]$files.Add($env:LINA_SHARE_FILE)
    [System.Windows.Forms.Clipboard]::SetFileDropList($files)
    $copied = $true
} catch {
    # The export is still available in Explorer if the clipboard is busy.
}

$opened = $false
$protocol = [Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey('discord\shell\open\command')
if ($null -ne $protocol) {
    try {
        if ($protocol.GetValue('')) {
            Start-Process -FilePath 'discord://-/channels/@me'
            $opened = $true
        }
    } catch {
        # An old protocol registration can survive Discord uninstall.
    } finally {
        $protocol.Dispose()
    }
}
if (-not $opened -and $env:LOCALAPPDATA) {
    $updater = Join-Path $env:LOCALAPPDATA 'Discord\Update.exe'
    if ([IO.File]::Exists($updater)) {
        try {
            Start-Process -FilePath $updater -ArgumentList '--processStart', 'Discord.exe'
            $opened = $true
        } catch {
            # Use the web client if the desktop launcher is unavailable.
        }
    }
}
if (-not $opened) {
    try {
        Start-Process -FilePath 'https://discord.com/channels/@me'
        $opened = $true
    } catch {
        # The handoff result lets the UI offer the export location.
    }
}
@{ openedDiscord = $opened; copiedFile = $copied } | ConvertTo-Json -Compress
''';

  static Future<void> revealFile(String path) async {
    final file = await _existingFile(path);
    await _runPowerShell(
      r'''
$explorer = Join-Path $env:SystemRoot 'explorer.exe'
Start-Process -FilePath $explorer -ArgumentList ('/select,"' + $env:LINA_SHARE_FILE + '"')
''',
      {'LINA_SHARE_FILE': file.path},
    );
  }

  static Future<File> _existingFile(String path) async {
    final file = File(path).absolute;
    if (!await file.exists()) {
      throw ExportedVideoMissing(file.path);
    }
    return file;
  }

  static Future<String> _runPowerShell(
    String script,
    Map<String, String> environment,
  ) async {
    if (!Platform.isWindows) {
      throw const WindowsSharingUnavailable();
    }
    final windows = Platform.environment['SystemRoot'];
    final executable = windows == null
        ? 'powershell.exe'
        : '$windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    final command = StringBuffer()..writeln(r"$ErrorActionPreference = 'Stop'");
    command.write(script);
    final bytes = <int>[
      for (final unit in command.toString().codeUnits) ...[
        unit & 255,
        unit >> 8,
      ],
    ];
    final result = await Process.run(executable, [
      '-NoLogo',
      '-NoProfile',
      '-NonInteractive',
      '-STA',
      '-EncodedCommand',
      base64Encode(bytes),
    ], environment: environment);
    if (result.exitCode != 0) {
      throw ProcessException(
        executable,
        const [],
        result.stderr.toString().trim(),
        result.exitCode,
      );
    }
    return result.stdout.toString().trim();
  }
}
