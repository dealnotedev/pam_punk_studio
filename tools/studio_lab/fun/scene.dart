// Original procedural fixture. No player files, fonts or third-party artwork.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const width = 360;
const height = 640;
const frames = 90;
const fps = 30;
const rate = 48000;
const stride = rate ~/ fps;
const beat = 42;

// Draw at half resolution so each pixel maps to one chroma sample. Triples
// are Y, Cb, Cr in limited-range BT.601.
typedef Color = (int, int, int);

void writeScene(File source) {
  const w = width ~/ 2;
  const h = height ~/ 2;
  const pixels = width * height;
  const ink = (26, 149, 134);
  const pink = (103, 174, 221);
  const mint = (198, 122, 45);
  const yellow = (216, 43, 151);
  const white = (235, 128, 128);
  final frame = Uint8List(pixels * 3 ~/ 2);
  void dot(int x, int y, Color c) {
    if (x < 0 || x >= w || y < 0 || y >= h) return;
    final i = y * 2 * width + x * 2;
    frame[i] = frame[i + 1] = frame[i + width] = frame[i + width + 1] = c.$1;
    frame[pixels + y * w + x] = c.$2;
    frame[pixels * 5 ~/ 4 + y * w + x] = c.$3;
  }

  void disk(int x, int y, int r, Color c, {int hole = 0}) {
    for (var v = -r; v <= r; v++) {
      for (var u = -r; u <= r; u++) {
        final d = u * u + v * v;
        if (d >= hole * hole && d <= r * r) dot(x + u, y + v, c);
      }
    }
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final glow = math.max(0, 72 - ((y - 192).abs() ~/ 2));
      dot(x, y, (20 + glow, 147 + glow ~/ 2, 131 + glow ~/ 2));
    }
  }
  final rng = math.Random(42);
  for (var i = 0; i < 140; i++) {
    dot(rng.nextInt(w), rng.nextInt(200), (100 + rng.nextInt(121), 142, 129));
  }
  for (var x = 0; x < w; x += 9) {
    final roof = 220 - rng.nextInt(38);
    for (var y = roof; y < 230; y++) {
      for (var j = 0; j < 9; j++) {
        final light = j % 3 == 2 && y % 4 == 1 && rng.nextInt(5) == 0;
        dot(x + j, y, light ? (x.isEven ? mint : pink) : ink);
      }
    }
  }
  for (var y = 230; y < h; y++) {
    final d = y - 220;
    for (var x = 0; x < w; x++) {
      final grid =
          ((x - 90) * 2 / d) % 1 < 2 / d ||
          const {10, 13, 19, 29, 45, 71}.contains(d);
      dot(x, y, grid ? (74, 175, 163) : ink);
    }
  }
  final background = Uint8List.fromList(frame);
  final output = source.openSync(mode: FileMode.write);
  try {
    for (var n = 0; n < frames; n++) {
      frame.setAll(0, background);
      final age = n - beat;
      disk(90, 160, 37, pink, hole: 35);
      disk(90, 160, 31, mint, hole: 30);
      for (var i = 0; i < 7; i++) {
        final a = i * 2 * math.pi / 7 + n / 18;
        disk(
          90 + (37 * math.cos(a)).round(),
          160 + (37 * math.sin(a)).round(),
          2,
          white,
        );
      }
      if (age >= 0 && age < 17) {
        final r = 12 + age * 5;
        disk(90, 160, r, yellow, hole: r - 2);
      }
      for (var trail = 12; trail >= 0; trail--) {
        final t = age - trail;
        final x = 90 + (t * 1.9).round();
        final y = 160 - (t * 2.4 + 11 * math.sin(t / 5)).round();
        disk(x, y, 8 - trail ~/ 2, trail > 4 ? pink : yellow);
        if (trail == 0) disk(x, y, 5, white);
      }
      output.writeFromSync(frame);
    }
  } finally {
    output.closeSync();
  }
}

// A quiet synthetic bed and a separate falling-pitch percussion hit.
Int16List tone(int samples, {required bool hit}) {
  final pcm = Int16List(samples);
  for (var i = 0; i < samples; i++) {
    final t = i / rate;
    final a = 2 * math.pi * t;
    final sample = hit
        ? 0.65 *
              math.exp(-20 * t) *
              math.sin(a * 65 + 43 * (1 - math.exp(-62 * t)))
        : 0.11 * math.sin(a * 240) +
              0.06 * math.sin(a * 360) +
              0.03 * math.sin(a * 600) * math.sin(a * 3);
    pcm[i] = (sample * 32767).round();
  }
  return pcm;
}

void writeWav(File file, Int16List pcm) {
  final data = ByteData(44 + pcm.lengthInBytes);
  void tag(int i, String name) =>
      data.buffer.asUint8List().setAll(i, name.codeUnits);
  void u32(int i, int value) => data.setUint32(i, value, Endian.little);
  void u16(int i, int value) => data.setUint16(i, value, Endian.little);
  tag(0, 'RIFF');
  u32(4, 36 + pcm.lengthInBytes);
  tag(8, 'WAVEfmt ');
  u32(16, 16);
  u16(20, 1);
  u16(22, 1);
  u32(24, rate);
  u32(28, rate * 2);
  u16(32, 2);
  u16(34, 16);
  tag(36, 'data');
  u32(40, pcm.lengthInBytes);
  for (var i = 0; i < pcm.length; i++) {
    data.setInt16(44 + i * 2, pcm[i], Endian.little);
  }
  file.writeAsBytesSync(data.buffer.asUint8List());
}
