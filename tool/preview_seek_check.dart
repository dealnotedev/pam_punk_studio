// Windows PowerShell, from the repository root with a full FFmpeg on PATH.
// Alternate dark and light gray every second, starting dark. The one-second
// Pause at 1 s holds a light frame. Every seek away lands on dark footage.
//
// $env:PAM_PREVIEW_FILE = "$PWD/build/seek.mp4"
// ffmpeg -f lavfi -i "color=0x131313:s=1920x1080:r=60:d=8,drawbox=color=0xf0f0f0:t=fill:enable='mod(trunc(t),2)'" `
//   -c:v libx264 -preset veryfast -g 60 -bf 3 -pix_fmt yuv420p $env:PAM_PREVIEW_FILE
// flutter build windows --profile -t tool/preview_seek_check.dart
// foreach ($env:PAM_PREVIEW_CPU in '0', '1') {
//   $env:PAM_PREVIEW_REPORT = "$PWD/build/seek-$env:PAM_PREVIEW_CPU.log"
//   Start-Process -Wait -WindowStyle Hidden -PassThru `
//     -FilePath build/windows/x64/runner/Profile/pam_punk_studio.exe
//   Get-Content $env:PAM_PREVIEW_REPORT
// }
// flutter build windows --profile
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/widgets.dart';
import 'package:pam_punk_studio/src/editor/source_player.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:win32/win32.dart' as win;
import 'package:window_manager/window_manager.dart';

Future<win.HWND> _showOffscreen() async {
  final title = 'Pam Punk Studio seek check $pid';
  await windowManager.ensureInitialized();
  await windowManager.setTitle(title);
  await windowManager.setPosition(const Offset(-4200, -2500));
  await windowManager.setSize(const Size(640, 400));
  final window = using(
    (arena) => win.FindWindow(null, arena.pcwstr(title)).value,
  );
  if (window.isNull) throw StateError('Cannot find the preview window');
  win.ShowWindow(window, win.SW_SHOWNOACTIVATE);
  return window;
}

// Capture the window as presented. Waiting for a Flutter frame or rendering
// the widget to an image can refresh a stale texture and hide the regression.
int _windowGray(win.HWND window) => using((arena) {
  final rect = arena<win.RECT>();
  if (!win.GetClientRect(window, rect).value) {
    throw StateError('Cannot measure the preview window');
  }
  final width = rect.ref.right, height = rect.ref.bottom;
  final dc = win.GetDC(window);
  if (!dc.isValid) throw StateError('GetDC failed');
  arena.onReleaseAll(() => win.ReleaseDC(window, dc));
  final copy = win.CreateCompatibleDC(dc);
  if (!copy.isValid) throw StateError('CreateCompatibleDC failed');
  arena.onReleaseAll(() => win.DeleteDC(copy));
  final bitmap = win.CreateCompatibleBitmap(dc, width, height);
  if (!bitmap.isValid) throw StateError('CreateCompatibleBitmap failed');
  arena.onReleaseAll(bitmap.close);
  final previous = win.SelectObject(copy, win.HGDIOBJ(bitmap));
  if (!previous.isValid) throw StateError('SelectObject failed');
  arena.onReleaseAll(() => win.SelectObject(copy, previous));

  const renderFullContent = 0x2;
  final flags = win.PRINT_WINDOW_FLAGS(win.PW_CLIENTONLY | renderFullContent);
  if (!win.PrintWindow(window, copy, flags)) {
    throw StateError('PrintWindow failed');
  }
  final pixel = win.GetPixel(copy, width ~/ 2, height ~/ 2);
  if (pixel == 0xffffffff) throw StateError('GetPixel failed');
  return win.GetRValue(pixel);
});

// A playhead, like the editor's, updates as soon as the seek starts. The
// decoded frame must reach the window even after that UI update has finished.
Widget _monitor(SourcePlayer player) => Directionality(
  textDirection: TextDirection.ltr,
  child: Stack(
    fit: StackFit.expand,
    children: [
      player.buildVideo(),
      Align(
        alignment: Alignment.bottomLeft,
        child: StreamBuilder<Duration>(
          stream: player.displayPositions,
          builder: (_, position) => SizedBox(
            width: 1 + (position.data?.inMilliseconds ?? 0) / 20,
            height: 3,
            child: const ColoredBox(color: Color(0xff00dd00)),
          ),
        ),
      ),
    ],
  ),
);

Future<int> _check(void Function(String) log) async {
  final window = await _showOffscreen();
  final engine = await VideoEngine.discover();
  final video = await engine.probe(Platform.environment['PAM_PREVIEW_FILE']!);
  final software = Platform.environment['PAM_PREVIEW_CPU'] == '1';
  final backend = software ? 'software' : 'd3d11va';
  final player = SourcePlayer(
    loadEngine: () async => engine,
    useHardware: !software,
  );
  try {
    runApp(_monitor(player));
    await player
        .openVideo(video, retryAt: Duration.zero)
        .timeout(const Duration(seconds: 10));
    await Future<void>.delayed(const Duration(milliseconds: 320));
    log(
      'backend=${player.backend} expected=$backend initial=${_windowGray(window)}',
    );
    final pause = Caption(
      id: 1,
      text: 'Pause',
      start: const Duration(seconds: 1),
      end: const Duration(seconds: 1) + TimeKind.pause.duration,
      timing: TimeEdit.defaults(TimeKind.pause),
    );
    final map = TimeMap(
      layers: [pause],
      start: Duration.zero,
      end: video.duration,
      sourceFrame: video.sourceFrame,
    );
    player.updateLayers([pause], const {}, selection: map);
    const hold = 1500;
    const outside = [3440, 5500, 440, 7500, 3140, 3440];
    final targets = [
      for (final ms in outside) ...[hold, ms],
    ];
    var bad = 0;
    for (final (index, ms) in targets.indexed) {
      final at = Duration(milliseconds: ms);
      if (index == 0) {
        player.showEdit(map, position: at, play: false);
      } else {
        await player.seek(at);
      }
      await Future<void>.delayed(const Duration(milliseconds: 260));
      final gray = _windowGray(window);
      final expected = ms == hold ? 240 : 19;
      final ok =
          !player.isPlaying &&
          player.position == at &&
          player.backend == backend &&
          (gray - expected).abs() <= 12;
      log(
        't=$ms displayed=$gray expected=$expected pos=${player.position.inMilliseconds} '
        'playing=${player.isPlaying} backend=${player.backend} ${ok ? 'OK' : 'FAIL'}',
      );
      if (!ok) bad++;
    }
    return bad;
  } finally {
    await player.dispose();
  }
}

Future<void> main() async {
  final report = File(Platform.environment['PAM_PREVIEW_REPORT']!);
  report.parent.createSync(recursive: true);
  report.writeAsStringSync('');
  void log(String line) =>
      report.writeAsStringSync('$line\n', mode: FileMode.append);
  try {
    WidgetsFlutterBinding.ensureInitialized();
    final bad = await _check(log);
    log('bad=$bad');
    exit(bad == 0 ? 0 : 2);
  } catch (error, stack) {
    log('error $error\n$stack');
    exit(1);
  }
}
