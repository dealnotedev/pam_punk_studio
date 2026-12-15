import 'dart:convert';
import 'dart:math' as math;

import 'package:pam_punk_studio/src/export/encoding_plan.dart';

/// Constant-rate output ticks. Derive every timestamp from the frame index.
final class FrameGrid {
  FrameGrid._(this._ticks, this._periodUs);

  factory FrameGrid(String rate) {
    final parts = rate.split('/');
    final n = int.parse(parts.first);
    final d = parts.length == 1 ? 1 : int.parse(parts.last);
    if (parts.length > 2 || n <= 0 || d <= 0) throw FormatException(rate);
    return FrameGrid._(n, d * Duration.microsecondsPerSecond);
  }

  final int _ticks;
  final int _periodUs;

  double get fps => _ticks * Duration.microsecondsPerSecond / _periodUs;

  int ptsUs(int frame) => (frame * _periodUs + _ticks ~/ 2) ~/ _ticks;

  // Matches the measured output of the editor's -t and fps filters.
  int frameCount(int durationUs) =>
      (durationUs * _ticks + _periodUs ~/ 2) ~/ _periodUs;

  /// The last tick at or before the playhead, clamped to the exported video.
  int previewFrame(int elapsedUs, int durationUs, {bool fromPlayer = false}) {
    final count = frameCount(durationUs);
    if (count < 1) throw StateError('Selection contains no video frame');
    // The historical clock check also covers timestamps truncated to whole
    // microseconds. Decoded timestamps and exact seeks use strict boundaries.
    final t = (elapsedUs + (fromPlayer ? 1 : 0)).clamp(0, durationUs);
    final candidate = frameCount(t);
    final index = ptsUs(candidate) > t ? candidate - 1 : candidate;
    return index.clamp(0, count - 1);
  }
}

/// The output canvas inside the available screen area, in logical pixels.
/// Use the plan dimensions as the available area for the export pass.
final class CanvasBox {
  CanvasBox._(this.left, this.top, this.width, this.height);

  factory CanvasBox.fit(ExportPlan plan, double availableW, double availableH) {
    final scale = math.min(availableW / plan.width, availableH / plan.height);
    final w = plan.width * scale;
    final h = plan.height * scale;
    return CanvasBox._((availableW - w) / 2, (availableH - h) / 2, w, h);
  }

  final double left, top, width, height;

  ({double x, double y})? anchor(double x, double y) {
    if (x < left || x >= left + width || y < top || y >= top + height) {
      return null;
    }
    return (x: (x - left) / width, y: (y - top) / height);
  }

  /// Map a canvas point back to the selected display crop before scaling.
  /// The caller supplies VideoInfo.frameSize, after rotation and SAR correction.
  ({double x, double y})? sourcePoint(
    double x,
    double y,
    ({int width, int height}) source,
    VideoCrop crop,
  ) {
    final a = anchor(x, y);
    if (a == null) return null;
    final region = crop.sourceSize(source);
    final origin = crop.origin(source);
    return (
      x: origin.x + a.x * region.width,
      y: origin.y + a.y * region.height,
    );
  }

  /// Screen-space rotation would distort the sticker in normalized units.
  /// Test in layer-local pixels after undoing rotation around its center.
  Layer? hit(List<Draw> draws, double x, double y) {
    if (anchor(x, y) == null) return null;
    for (final d in draws.reversed) {
      final dx = x - d.x;
      final dy = y - d.y;
      final c = math.cos(d.angle);
      final s = math.sin(d.angle);
      if ((c * dx + s * dy).abs() <= d.width / 2 &&
          (c * dy - s * dx).abs() <= d.width / (2 * d.layer.aspect)) {
        return d.layer;
      }
    }
    return null;
  }
}

enum Kind { text, sticker }

typedef Draw = ({Layer layer, double x, double y, double width, double angle});

/// Source-anchored microseconds, canvas-relative center and width.
/// The rasterizer supplies aspect from the natural bounds of each asset.
final class Layer {
  const Layer(
    this.id,
    this.kind,
    this.content,
    this.startUs,
    this.endUs,
    this.x,
    this.y,
    this.width,
    this.aspect,
    this.angle,
  );

  // A preset instance uses IDs of the form group/child.
  final String id;
  final Kind kind;
  final String content;
  final int startUs, endUs;
  final double x, y, width, aspect, angle;

  Layer edit({String? content, double? x, double? y, double? aspect}) => Layer(
    id,
    kind,
    content ?? this.content,
    startUs,
    endUs,
    x ?? this.x,
    y ?? this.y,
    width,
    aspect ?? this.aspect,
    angle,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'kind': kind.name,
    'content': content,
    'startUs': startUs,
    'endUs': endUs,
    'x': x,
    'y': y,
    'width': width,
    'aspect': aspect,
    'angle': angle,
  };

  factory Layer.fromJson(Map<String, dynamic> m) {
    double value(String field) => (m[field] as num).toDouble();
    return Layer(
      m['id'],
      Kind.values.byName(m['kind']),
      m['content'],
      m['startUs'],
      m['endUs'],
      value('x'),
      value('y'),
      value('width'),
      value('aspect'),
      value('angle'),
    );
  }
}

/// Immutable snapshots. The caller owns the undo stack and the source file.
final class Scene {
  Scene(this.inUs, this.outUs, this.crop, Iterable<Layer> layers)
    : layers = List.unmodifiable(layers) {
    final seen = <String>{};
    if (inUs < 0 || outUs <= inUs) throw ArgumentError('Invalid trim');
    for (final l in this.layers) {
      if (!seen.add(l.id) ||
          l.startUs < 0 ||
          l.endUs <= l.startUs ||
          l.aspect <= 0 ||
          l.width <= 0 ||
          ![l.x, l.y, l.width, l.aspect, l.angle].every((v) => v.isFinite)) {
        throw ArgumentError('Invalid layer ${l.id}');
      }
    }
  }

  final int inUs, outUs;
  final VideoCrop? crop;
  final List<Layer> layers;

  Scene cheer(String group, int atUs) => Scene(inUs, outUs, crop, [
    ...layers,
    Layer(
      '$group/burst',
      Kind.sticker,
      'sticker.png',
      atUs,
      atUs + 1200000,
      .75,
      .25,
      .30,
      1,
      .15,
    ),
    Layer(
      '$group/caption',
      Kind.text,
      'I HAVE A PLAN',
      atUs + 100000,
      atUs + 1100000,
      .50,
      .25,
      .80,
      5,
      -.09,
    ),
  ]);

  Scene replace(Layer edited) {
    final index = layers.indexWhere((l) => l.id == edited.id);
    if (index < 0) throw ArgumentError(edited.id);
    return Scene(inUs, outUs, crop, [...layers]..[index] = edited);
  }

  String save() => jsonEncode({
    'version': 1,
    'inUs': inUs,
    'outUs': outUs,
    'crop': crop?.aspectRatioLabel,
    if (crop != null) ...{'cropX': crop!.x, 'cropY': crop!.y},
    'layers': layers,
  });

  factory Scene.load(String json) {
    final m = jsonDecode(json) as Map<String, dynamic>;
    if (m['version'] != 1) throw const FormatException('Unknown scene version');
    // The first snapshots used enum names and always centered the crop.
    final crop = switch (m['crop']) {
      null => null,
      'vertical' || '9:16' => VideoCrop.vertical,
      'square' || '1:1' => VideoCrop.square,
      '16:9' => VideoCrop.wide,
      _ => throw const FormatException('Unknown crop'),
    };
    return Scene(
      m['inUs'],
      m['outUs'],
      crop?.positioned(
        (m['cropX'] as num?)?.toDouble() ?? .5,
        (m['cropY'] as num?)?.toDouble() ?? .5,
      ),
      [for (final l in m['layers']) Layer.fromJson(l)],
    );
  }
}

/// Both clients sample the same plan. The optional time index is an
/// experiment for sparse timelines and preserves paint order within each bin.
final class Sampler {
  Sampler(this.scene, this.canvas, this.grid, {bool indexed = false}) {
    if (!indexed) return;
    _bins = {};
    for (final layer in scene.layers) {
      final first = math.max(layer.startUs, scene.inUs) ~/ _binUs;
      final stop = math.min(layer.endUs, scene.outUs);
      for (var i = first; i * _binUs < stop; i++) {
        (_bins![i] ??= []).add(layer);
      }
    }
  }

  static const _binUs = 500000;
  final Scene scene;
  final CanvasBox canvas;
  final FrameGrid grid;
  Map<int, List<Layer>>? _bins;

  List<Draw> preview(int sourceUs, {bool fromPlayer = false}) => frame(
    grid.previewFrame(
      sourceUs - scene.inUs,
      scene.outUs - scene.inUs,
      fromPlayer: fromPlayer,
    ),
  );

  List<Draw> frame(int index) {
    final t = scene.inUs + grid.ptsUs(index);
    if (index < 0 || index >= grid.frameCount(scene.outUs - scene.inUs)) {
      throw RangeError.value(index);
    }
    final candidates = _bins == null
        ? scene.layers
        : _bins![t ~/ _binUs] ?? const <Layer>[];
    final result = <Draw>[];
    for (final layer in candidates) {
      if (t < layer.startUs || t >= layer.endUs) continue;
      final u = ((t - layer.startUs) / 200000).clamp(0.0, 1.0);
      final remaining = (1 - u) * (1 - u);
      result.add((
        layer: layer,
        x: canvas.left + layer.x * canvas.width,
        y: canvas.top + layer.y * canvas.height,
        width: layer.width * canvas.width * (1 - .5 * remaining),
        angle: layer.angle - remaining * .3,
      ));
    }
    return result;
  }
}
