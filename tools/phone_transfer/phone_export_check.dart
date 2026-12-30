// Run from the repository root after building the Windows release:
// dart run tools/phone_transfer/phone_export_check.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/audio_mix.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

Future<void> main() async {
  final tools = Directory('build/windows/x64/runner/Release/ffmpeg/bin')
      .absolute;
  final ffmpeg = File.fromUri(tools.uri.resolve('ffmpeg.exe'));
  final ffprobe = File.fromUri(tools.uri.resolve('ffprobe.exe'));
  if (!Platform.isWindows || !ffmpeg.existsSync() || !ffprobe.existsSync()) {
    throw StateError(
      'Build the Windows release and run from the repository root.',
    );
  }
  final root = Directory('build/phone-transfer').absolute;
  await root.create(recursive: true);
  final run = await root.createTemp('phone-export-');
  File file(String name) => File.fromUri(run.uri.resolve(name));
  final engine = VideoEngine.withTools(
    ffmpeg: ffmpeg.path,
    ffprobe: ffprobe.path,
    workspaceRoot: run,
    hardware: HardwareSupport.none,
  );
  final source = file('source.mp4');
  try {
    await _makeSource(ffmpeg, source);
    final video = await engine.probe(source.path);
    if (!video.hasAudio || video.frameSize != (width: 360, height: 640)) {
      throw StateError('Invalid synthetic input.');
    }

    // Exercise encoder fallback with real CPU output even on a PC with a GPU.
    const duration = Duration(seconds: 8);
    final phone = VideoEngine.planPhoneExport(
      video,
      duration,
      encoder: HevcEncoder.nvenc,
    )!;
    final discord = VideoEngine.planExport(video, duration)!;
    ExportPlan? encoded;
    final result = await engine
        .encode(
          video: video,
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 1) + duration,
          plan: phone,
          onProgress: (progress) => encoded = progress.plan,
          outputPath: file('phone.mp4').path,
        )
        .result;
    final bytes = await result.length();
    if (phone.encoder != HevcEncoder.nvenc ||
        encoded?.encoder != HevcEncoder.x265 ||
        encoded?.isPhone != true) {
      throw StateError('The CPU fallback lost the phone export profile.');
    }
    if (!phone.isPhone ||
        !phone.fitsSize(bytes) ||
        discord.fitsSize(bytes) ||
        bytes <= DiscordUploadLimit.defaultLimit.bytes ||
        bytes > phoneMaxBytes) {
      throw StateError(
        'Expected a file above the default Discord limit and within the '
        'phone limit, got $bytes bytes.',
      );
    }
    await _verify(ffprobe, result, height: 640, seconds: 8, audio: true);

    final crop = VideoEngine.planPhoneExport(
      video,
      const Duration(seconds: 1),
      crop: VideoCrop.square,
      sourceMuted: true,
    )!;
    final muted = await engine
        .encode(
          video: video,
          start: Duration.zero,
          end: const Duration(seconds: 1),
          plan: crop,
          audio: AudioMix(const [], sourceMuted: true),
          outputPath: file('muted.mp4').path,
        )
        .result;
    await _verify(ffprobe, muted, height: 360, seconds: 1, audio: false);
    stdout.writeln('Phone MP4 verified ($bytes bytes): ${result.path}');
  } finally {
    if (await source.exists()) await source.delete();
  }
}

// The moving test chart on a seeded, high-detail background makes the
// encoded media exceed the default Discord limit without padding the MP4.
Future<void> _makeSource(File ffmpeg, File output) async {
  final noise = File.fromUri(output.uri.resolve('noise.gray'));
  final tone = File.fromUri(output.uri.resolve('tone.pcm'));
  try {
    final random = Random(42);
    final frames = Uint8List(360 * 640 * 30);
    for (var i = 0; i < frames.length; i++) {
      frames[i] = random.nextInt(256);
    }
    await noise.writeAsBytes(frames);
    final samples = Int16List(48000);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = (1500 * sin(2 * pi * 440 * i / 48000)).round();
    }
    await tone.writeAsBytes(samples.buffer.asUint8List());
    final source = await Process.run(ffmpeg.path, [
      '-v',
      'error',
      '-nostdin',
      '-n',
      '-stream_loop',
      '9',
      '-f',
      'rawvideo',
      '-pixel_format',
      'gray',
      '-video_size',
      '360x640',
      '-framerate',
      '30',
      '-i',
      noise.path,
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=180x320:rate=30:duration=10',
      '-stream_loop',
      '9',
      '-f',
      's16le',
      '-ar',
      '48000',
      '-ac',
      '1',
      '-i',
      tone.path,
      '-filter_complex',
      '[0:v][1:v]overlay=90:160[chart]',
      '-map',
      '[chart]',
      '-map',
      '2:a',
      '-t',
      '10',
      '-c:v',
      'mjpeg',
      '-q:v',
      '2',
      '-c:a',
      'aac',
      output.path,
    ]);
    if (source.exitCode != 0) throw StateError(source.stderr as String);
  } finally {
    if (await noise.exists()) await noise.delete();
    if (await tone.exists()) await tone.delete();
  }
}

Future<void> _verify(
  File ffprobe,
  File clip, {
  required int height,
  required int seconds,
  required bool audio,
}) async {
  final result = await Process.run(ffprobe.path, [
    '-v',
    'error',
    '-show_entries',
    'stream=codec_type,codec_name,codec_tag_string,width,height,avg_frame_rate,nb_frames',
    '-of',
    'json',
    '-i',
    clip.path,
  ]);
  if (result.exitCode != 0) throw StateError(result.stderr as String);
  final streams = jsonDecode(result.stdout as String)['streams'] as List;
  final picture = streams.singleWhere((s) => s['codec_type'] == 'video');
  final sound = streams.where((s) => s['codec_type'] == 'audio');
  if (picture['codec_name'] != 'hevc' ||
      picture['codec_tag_string'] != 'hvc1' ||
      picture['width'] != 360 ||
      picture['height'] != height ||
      picture['avg_frame_rate'] != '30/1' ||
      picture['nb_frames'] != '${30 * seconds}' ||
      (audio ? sound.single['codec_name'] != 'aac' : sound.isNotEmpty)) {
    throw StateError('Unexpected phone export tracks: $streams');
  }
}
