import 'package:material_ui/material_ui.dart';

import 'punk_surface.dart';
import 'themes.dart';

/// An inset progress track. A null value indicates ongoing work of unknown duration.
class PunkProgressBar extends StatelessWidget {
  const PunkProgressBar({super.key, this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gradient = LinearGradient(
      colors: [theme.accentColor, theme.colorScheme.secondary],
    );
    return PunkSurface(
      depth: PunkDepth.inset,
      radius: 8,
      color: theme.inputBackground,
      padding: const EdgeInsets.all(2),
      child: _ProgressMotion(
        indeterminate: value == null,
        child: ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: gradient.createShader,
          child: LinearProgressIndicator(
            value: value,
            minHeight: 5,
            borderRadius: BorderRadius.circular(8),
            backgroundColor: Colors.transparent,
          ),
        ),
      ),
    );
  }
}

/// A small arc in a recessed circular track. The calling control supplies its
/// size and can override the color for contrast on a primary action.
class PunkActivityIndicator extends StatelessWidget {
  const PunkActivityIndicator({
    super.key,
    this.color,
    this.strokeWidth = 2,
    this.semanticsLabel,
  });

  final Color? color;
  final double strokeWidth;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final foreground = color ?? Theme.of(context).accentColor;
    return _ProgressMotion(
      indeterminate: true,
      child: PunkSurface(
        depth: PunkDepth.inset,
        radius: 40,
        color: Colors.transparent,
        child: CircularProgressIndicator(
          color: foreground,
          backgroundColor: foreground.withValues(alpha: .15),
          strokeWidth: strokeWidth,
          strokeCap: StrokeCap.round,
          strokeAlign: CircularProgressIndicator.strokeAlignInside,
          semanticsLabel: semanticsLabel,
        ),
      ),
    );
  }
}

/// Hold a visible part of the indeterminate animation when motion is disabled.
/// Keeping the value null also avoids announcing a fictional percentage.
class _ProgressMotion extends StatelessWidget {
  const _ProgressMotion({required this.indeterminate, required this.child});

  final bool indeterminate;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      indeterminate && MediaQuery.disableAnimationsOf(context)
      ? _StillProgress(child: child)
      : child;
}

class _StillProgress extends StatefulWidget {
  const _StillProgress({required this.child});
  final Widget child;

  @override
  State<_StillProgress> createState() => _StillProgressState();
}

class _StillProgressState extends State<_StillProgress>
    with SingleTickerProviderStateMixin {
  late final _frame = AnimationController(vsync: this, value: .31);

  @override
  void dispose() {
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TickerMode(
    enabled: false,
    child: ProgressIndicatorTheme(
      data: ProgressIndicatorTheme.of(context).copyWith(controller: _frame),
      child: widget.child,
    ),
  );
}
