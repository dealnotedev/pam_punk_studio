import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// One shader program is shared by the video, thumbnail tiles and copied frames.
/// Each filter owns its bindings so a hover cannot change the video.
abstract final class EffectShader {
  static const asset = 'shaders/studio_effects.frag';
  static final program = ui.FragmentProgram.fromAsset(asset);

  static ui.ImageFilter bind(ui.FragmentShader shader, Float32List frame) {
    setParameters(shader, frame);
    return ui.ImageFilter.shader(shader);
  }

  static void setParameters(ui.FragmentShader shader, Float32List frame) {
    // The first vec2 is the physical texture size set by Impeller.
    for (var i = 0; i < frame.length; i++) {
      shader.setFloat(i + 2, frame[i]);
    }
  }
}

/// Keep the native video texture mounted when entering and leaving an effect.
/// Changing an input frame repaints the texture even for a constant filter.
class EffectPreview extends StatefulWidget {
  const EffectPreview({
    super.key,
    required this.frame,
    required this.child,
    this.onUnsupported,
  });

  final Float32List? frame;
  final Widget child;
  final VoidCallback? onUnsupported;

  @override
  State<EffectPreview> createState() => _EffectPreviewState();
}

class _EffectPreviewState extends State<EffectPreview> {
  static final _identity = ui.ImageFilter.blur(sigmaX: 0, sigmaY: 0);
  ui.ImageFilter? _filter;
  ui.FragmentShader? _shader;
  bool _requested = false;

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(EffectPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.frame, widget.frame)) _update();
  }

  Future<void> _load() async {
    if (ui.ImageFilter.isShaderFilterSupported) {
      try {
        final program = await EffectShader.program;
        if (!mounted) return;
        _shader = program.fragmentShader();
        setState(_update);
        return;
      } catch (error) {
        debugPrint('Video effect shader unavailable: $error');
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onUnsupported?.call();
    });
  }

  void _update() {
    final frame = widget.frame;
    final shader = _shader;
    if (frame == null) {
      _filter = null;
    } else if (shader != null) {
      _filter = EffectShader.bind(shader, frame);
    } else if (!_requested) {
      _requested = true;
      _load();
    }
  }

  @override
  Widget build(BuildContext context) => ImageFiltered(
    enabled: _filter != null,
    imageFilter: _filter ?? _identity,
    child: widget.child,
  );

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }
}
