// End-to-end comparison with a procedural 30 fps clip and a synthetic sound.
// flutter test --no-pub tools/studio_lab/composite_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import 'take.dart';
import 'fun/preset.dart';

const _root = 'build/studio_lab/demo';
const _w = 720;
const _h = 1280;
const _frames = [3, 5, 20, 41, 42, 47, 50, 56, 58, 68, 77, 78, 96];
Uint8List _run(String binary, List<String> args) {
  final r = Process.runSync(binary, [
    '-v',
    'error',
    ...args,
  ], stdoutEncoding: null);
  expect(r.exitCode, 0, reason: r.stderr as String);
  return r.stdout as Uint8List;
}

void _compare(
  String name,
  Map<int, Uint8List> references,
  StringBuffer report,
) {
  final path = '$_root/$name.mp4';
  final metadata =
      jsonDecode(
            utf8.decode(
              _run('ffprobe', [
                '-count_frames',
                '-show_streams',
                '-of',
                'json',
                path,
              ]),
            ),
          )['streams']
          as List;
  final video = metadata.firstWhere((s) => s['codec_type'] == 'video');
  final audio = metadata.firstWhere((s) => s['codec_type'] == 'audio');
  expect(
    [
      video['width'],
      video['height'],
      video['nb_read_frames'],
      video['avg_frame_rate'],
    ],
    [_w, _h, '105', '30/1'],
  );
  expect(double.parse(audio['duration']), closeTo(3.5, .022));
  final bytes = _run('ffmpeg', [
    '-i',
    path,
    '-vf',
    "select='${_frames.map((f) => 'eq(n,$f)').join('+')}'",
    '-fps_mode',
    'passthrough',
    '-pix_fmt',
    'rgba',
    '-f',
    'rawvideo',
    '-',
  ]);
  expect(bytes.length, _frames.length * _w * _h * 4);
  var start = 0;
  for (final i in _frames) {
    final ref = references[i]!;
    var sum = 0, large = 0;
    for (var p = 0; p < ref.length; p++) {
      if (p % 4 == 3) continue;
      final err = (bytes[start + p] - ref[p]).abs();
      sum += err;
      if (err > 32) large++;
    }
    final mae = sum / (_w * _h * 3);
    report.writeln(
      '$name,$i,${mae.toStringAsFixed(3)},${(100 * large / (_w * _h * 3)).toStringAsFixed(3)}',
    );
    expect(mae, lessThan(5), reason: '$name frame $i');
    expect(large / (_w * _h * 3), lessThan(.04), reason: '$name frame $i');
    start += ref.length;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Render a saved scene over Hang Time and check both MP4 files',
    () async {
      await (FontLoader(Themes.fontFamily)..addFont(
            rootBundle.load(
              'packages/pam_punk_ui/assets/fonts/chakra_petch/ChakraPetch-BoldItalic.ttf',
            ),
          ))
          .load();
      final take = Take(_root, hang, originalLayers)..prepare();
      addTearDown(take.dispose);
      final references = <int, Uint8List>{};
      final report = StringBuffer(
        'method,frame,rgb_mae,percent_channels_over_32\n',
      );
      const rounds = int.fromEnvironment('STUDIO_ROUNDS', defaultValue: 1);
      final times = StringBuffer('round,method,wall_ms\n');
      for (var i = rounds > 1 ? 0 : 1; i <= rounds; i++) {
        for (final tile in (i.isEven ? [true, false] : [false, true])) {
          final ms = await take.encode(
            tile: tile,
            references: references,
            picks: _frames.toSet(),
          );
          final method = tile ? 'tile' : 'canvas';
          stdout.writeln('$method took $ms ms');
          if (i > 0) times.writeln('$i,$method,$ms');
        }
      }
      for (final method in ['canvas', 'tile']) {
        _compare(method, references, report);
      }
      File('$_root/composite.csv').writeAsStringSync(times.toString());
      File('$_root/parity.csv').writeAsStringSync(report.toString());
      _run('ffmpeg', [
        '-y',
        '-i',
        '$_root/canvas.mp4',
        '-vf',
        "select='eq(n,20)+eq(n,50)+eq(n,68)+eq(n,96)',"
            'scale=270:480:flags=lanczos,tile=4x1:padding=4:color=0x171529',
        '-frames:v',
        '1',
        '$_root/sequence.png',
      ]);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
