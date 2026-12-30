import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import '../media/timeline_thumbnails.dart';
import 'encoding_artwork.dart';
import 'export_media_frame.dart';
import 'export_session.dart';

class EncodingEffect extends StatefulWidget {
  const EncodingEffect({
    super.key,
    required this.progress,
    required this.percentage,
    required this.status,
    required this.semanticsLabel,
    required this.stopping,
    required this.attempt,
    required this.attemptProgress,
    required this.aspectRatio,
    required this.readFrame,
  });

  final double? progress;
  final String? percentage;
  final String status;
  final String semanticsLabel;
  final bool stopping;
  final int attempt;
  final double attemptProgress;

  /// Audio exports show progress without reserving a video preview.
  final double? aspectRatio;
  final EncodingFrameReader? readFrame;

  @override
  State<EncodingEffect> createState() => _EncodingEffectState();
}

class _EncodingEffectState extends State<EncodingEffect> {
  final _styles = EncodingStyle.values.toList()..shuffle();
  EncodingStyle get _style => _styles[(widget.attempt - 1) % _styles.length];
  ThumbnailCancellation? _pending;
  ui.Image? _frame;
  ui.Image? _previous;

  @override
  void initState() {
    super.initState();
    _requestFrame();
  }

  void _requestFrame() {
    final read = widget.readFrame;
    if (widget.aspectRatio == null || read == null || widget.stopping) {
      _previous?.dispose();
      _previous = null;
      return;
    }
    final token = _pending = ThumbnailCancellation();
    unawaited(_load(read, token));
  }

  // The video preview is optional. A failed read must never fail the export.
  Future<void> _load(
    EncodingFrameReader read,
    ThumbnailCancellation token,
  ) async {
    final attempt = widget.attempt;
    ui.Image? image;
    try {
      final bytes = await read(attempt, token);
      if (bytes != null && !token.isCancelled) image = await _decode(bytes);
    } on Object {
      // Keep the progress controls usable even if the preview is unavailable.
    }
    if (image == null) {
      if (!token.isCancelled && _previous != null) {
        _previous!.dispose();
        setState(() => _previous = null);
      }
      return;
    }
    if (token.isCancelled) {
      image.dispose();
      return;
    }
    setState(() => _frame = image);
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  @override
  void didUpdateWidget(covariant EncodingEffect oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.stopping) _pending?.cancel();
    if (widget.attempt != oldWidget.attempt ||
        widget.readFrame != oldWidget.readFrame) {
      _pending?.cancel();
      _previous?.dispose();
      _previous = _frame;
      _frame = null;
      _requestFrame();
    }
  }

  @override
  void dispose() {
    _pending?.cancel();
    _frame?.dispose();
    _previous?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = widget.progress ?? 0;
    final still = MediaQuery.disableAnimationsOf(context) || widget.stopping;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.aspectRatio case final ratio?) ...[
          ExportMediaFrame(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_frame case final frame?)
                  ExportMediaContent(
                    aspectRatio: ratio,
                    child: EncodingArtwork(
                      key: ObjectKey(frame),
                      frame: frame,
                      style: _style,
                      progress: widget.attemptProgress,
                      motion: !still,
                    ),
                  ),
                if (_previous case final previous?)
                  if (_frame == null)
                    RawImage(image: previous, fit: BoxFit.contain)
                  else
                    _PreviousFrame(
                      key: ObjectKey(previous),
                      image: previous,
                      motion: !still,
                    ),
              ],
            ),
          ),
          const Gap(10),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                widget.status,
                style: TextStyle(
                  color: theme.textColorPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const Gap(12),
            Semantics(
              container: true,
              label: widget.semanticsLabel,
              value: widget.percentage,
              excludeSemantics: true,
              child: Text(
                widget.percentage ?? '—',
                style: TextStyle(
                  color: theme.accentColor,
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  fontStyle: FontStyle.italic,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const Gap(6),
        ExcludeSemantics(
          child: TweenAnimationBuilder<double>(
            key: ValueKey(still),
            tween: Tween(begin: still ? progress : 0.0, end: progress),
            duration: still ? Duration.zero : const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
            builder: (context, value, _) => PunkProgressBar(value: value),
          ),
        ),
      ],
    );
  }
}

/// Shrink the completed still into a print in the corner on retry.
class _PreviousFrame extends StatelessWidget {
  const _PreviousFrame({super.key, required this.image, required this.motion});

  final ui.Image image;
  final bool motion;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: motion ? 0.0 : 1.0, end: 1.0),
      duration: motion ? const Duration(milliseconds: 460) : Duration.zero,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Padding(
        padding: EdgeInsets.all(10 * t),
        child: Align(
          alignment: Alignment(t, -t),
          child: FractionallySizedBox(
            widthFactor: 1 - .88 * t,
            heightFactor: 1 - .88 * t,
            child: Transform.rotate(
              angle: .075 * t,
              child: Center(
                child: AspectRatio(
                  aspectRatio: image.width / image.height,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF2EFFF),
                      boxShadow: Theme.of(context).cardShadow,
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(2 * t),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      child: RawImage(image: image, fit: BoxFit.cover),
    ),
  );
}
