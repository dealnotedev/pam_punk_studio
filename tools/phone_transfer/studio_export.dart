// Build a matching HEVC sample for the Pion phone test from the H.264 demo.
import 'dart:io';

import 'package:pam_punk_studio/src/media/video_engine.dart';

Future<void> main() async {
  final root = Directory('build/phone-transfer').absolute;
  final tools = Directory('build/windows/x64/runner/Release/ffmpeg/bin')
      .absolute;
  final source = File('docs/images/studio-demo.mp4').absolute;
  final output = File.fromUri(root.uri.resolve('studio-demo-hevc.mp4'));
  if (!Platform.isWindows || !tools.existsSync() || !source.existsSync()) {
    throw StateError(
      'Run from the repository root after building the Windows release.',
    );
  }
  if (output.existsSync()) {
    throw StateError('The HEVC demo already exists at ${output.path}.');
  }
  await root.create(recursive: true);
  final engine = VideoEngine.withTools(
    ffmpeg: File.fromUri(tools.uri.resolve('ffmpeg.exe')).path,
    ffprobe: File.fromUri(tools.uri.resolve('ffprobe.exe')).path,
    workspaceRoot: root,
    hardware: HardwareSupport.none,
  );
  final video = await engine.probe(source.path);
  final plan = VideoEngine.planExport(video, video.duration)!;
  final result = await engine
      .encode(
        video: video,
        start: Duration.zero,
        end: video.duration,
        outputPath: output.path,
        plan: plan,
      )
      .result;
  stdout.writeln(result.path);
}
