import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

final class ExportedVideoMissing implements Exception {
  const ExportedVideoMissing(this.path);

  final String path;
}

final class WindowsExplorerUnavailable implements Exception {
  const WindowsExplorerUnavailable();
}

class WindowsExplorer {
  WindowsExplorer._();

  /// Let Windows choose the associated app. Pass the path as a single file,
  /// including when its name contains quotes or shell metacharacters.
  static Future<void> openVideo(String path) async {
    if (!Platform.isWindows) throw const WindowsExplorerUnavailable();
    final file = File(path).absolute;
    if (path.contains('\u0000') || !await file.exists()) {
      throw FileSystemException('Video file unavailable', path);
    }
    await Isolate.run(() => _openFile(file.path));
  }

  static void _openFile(String path) {
    final initialized = CoInitializeEx(COINIT_APARTMENTTHREADED);
    if (initialized.isError) throw WindowsException(initialized);
    try {
      using((arena) {
        final result = ShellExecute(
          null,
          arena.pcwstr('open'),
          arena.pcwstr(path),
          null,
          null,
          SW_SHOWNORMAL,
        );
        if (result.address <= 32) {
          throw FileSystemException('Could not open video', path);
        }
      });
    } finally {
      CoUninitialize();
    }
  }

  static Future<void> openDirectory(
    Directory directory, {
    bool createIfMissing = true,
  }) async {
    if (!Platform.isWindows) {
      throw const WindowsExplorerUnavailable();
    }

    final folder = directory.absolute;
    if (createIfMissing) {
      await folder.create(recursive: true);
    } else if (!await folder.exists()) {
      throw FileSystemException('Folder unavailable', folder.path);
    }
    final windows = Platform.environment['SystemRoot'];
    await Process.start(
      windows == null ? 'explorer.exe' : '$windows\\explorer.exe',
      [folder.path],
      mode: ProcessStartMode.detached,
    );
  }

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
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class ExportFileExplorer
{
    [DllImport("ole32.dll")]
    private static extern int CoInitialize(IntPtr reserved);

    [DllImport("ole32.dll")]
    private static extern void CoUninitialize();

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SHParseDisplayName(
        string path, IntPtr bindContext, out IntPtr item, uint attributes, IntPtr resultAttributes);

    [DllImport("shell32.dll", ExactSpelling = true)]
    private static extern int SHOpenFolderAndSelectItems(
        IntPtr folder, uint count, IntPtr items, uint flags);

    public static void Reveal(string path)
    {
        Marshal.ThrowExceptionForHR(CoInitialize(IntPtr.Zero));
        IntPtr item = IntPtr.Zero;
        try
        {
            Marshal.ThrowExceptionForHR(SHParseDisplayName(path, IntPtr.Zero, out item, 0, IntPtr.Zero));
            // With zero child items, Shell opens this item's parent and selects it.
            Marshal.ThrowExceptionForHR(SHOpenFolderAndSelectItems(item, 0, IntPtr.Zero, 0));
        }
        finally
        {
            Marshal.FreeCoTaskMem(item);
            CoUninitialize();
        }
    }
}
'@
[ExportFileExplorer]::Reveal($env:PAM_PUNK_STUDIO_EXPORT_FILE)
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
        '-Sta',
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
