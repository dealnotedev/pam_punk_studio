import 'dart:io';

import '../catalog/clip_file_key.dart';
import '../media/video_engine.dart';
import 'text/caption.dart';
import 'text/caption_controller.dart';
import 'text/caption_store.dart';
import 'time/time_map.dart';

/// Freeze the requested edit before showing confirmation or awaiting hardware.
/// A failed project read only permits an explicit local, layer-free export.
final class ProjectExport {
  ProjectExport._(
    this.video,
    this.key,
    this.frame,
    this.layers, {
    required this.clock,
    required this.sourceMuted,
    required this.withoutLayers,
  });

  final VideoInfo video;
  final ClipFileKey key;
  final ProjectFraming frame;
  final List<Caption> layers;
  final bool sourceMuted;
  final bool withoutLayers;
  final TimeMap clock;

  static ProjectExport? capture(
    CaptionController controller,
    VideoInfo video,
    ProjectFraming frame, {
    required bool withoutLayers,
    required bool posting,
  }) {
    final key = controller.sourceKey;
    if (key == null || !identical(controller.source, video)) return null;
    if (withoutLayers) {
      if (posting || !controller.canExportWithoutLayers) return null;
      return ProjectExport._(
        video,
        key,
        frame,
        const [],
        clock: controller.timeMap.withCut(frame.start, frame.end),
        sourceMuted: false,
        withoutLayers: true,
      );
    }
    if (!controller.ready || controller.framing != frame) return null;
    return ProjectExport._(
      video,
      key,
      frame,
      controller.layers,
      clock: controller.timeMap,
      sourceMuted: controller.sourceMuted,
      withoutLayers: false,
    );
  }

  bool matches(
    CaptionController controller,
    VideoInfo? current,
    ProjectFraming selection,
  ) =>
      identical(current, video) &&
      identical(controller.source, video) &&
      controller.sourceKey == key &&
      selection == frame &&
      (withoutLayers
          ? controller.canExportWithoutLayers
          : controller.ready &&
                controller.sourceMuted == sourceMuted &&
                controller.framing == frame &&
                identical(controller.layers, layers));

  Future<bool> verifySource(CaptionStore store) async {
    try {
      return await store.identify(video) == key;
    } on FileSystemException {
      return false;
    }
  }
}
