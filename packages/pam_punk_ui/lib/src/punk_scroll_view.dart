import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'punk_surface.dart';
import 'themes.dart';

/// Decorates one scrollable without creating another viewport or controller.
/// Keep headers outside this widget and put end padding inside the scrollable.
class PunkScrollView extends StatelessWidget {
  const PunkScrollView({
    super.key,
    required this.child,
    this.fadeExtent = 44,
    this.background,
    this.showScrollbar = true,
    this.thumbVisibility = false,
    this.thickness = 6,
  }) : assert(fadeExtent >= 0),
       assert(thickness > 0);

  final Widget child;
  final double fadeExtent;
  final Color? background;
  final bool showScrollbar;
  final bool thumbVisibility;
  final double thickness;

  @override
  Widget build(BuildContext context) {
    final settings = (
      extent: fadeExtent,
      background: background,
      scrollbar: showScrollbar,
      persistent: thumbVisibility,
      thickness: thickness,
    );
    return _Style(
      settings: settings,
      child: ScrollConfiguration(
        behavior: _ScrollBehavior(ScrollConfiguration.of(context)),
        child: child,
      ),
    );
  }
}

typedef _Settings = ({
  double extent,
  Color? background,
  bool scrollbar,
  bool persistent,
  double thickness,
});

/// Keep visual changes independent of the scroll behavior so that adjusting
/// the fade or thumb preserves the scroll position.
class _Style extends InheritedWidget {
  const _Style({required this.settings, required super.child});
  final _Settings settings;

  @override
  bool updateShouldNotify(_Style oldWidget) => settings != oldWidget.settings;
}

/// Flutter supplies the scrollable's effective controller here, including for
/// a scrollable that manages its own. Restore the ambient behavior below this
/// viewport so nested editors and pickers retain their own scrolling rules.
class _ScrollBehavior extends ScrollBehavior {
  const _ScrollBehavior(this.parent);
  final ScrollBehavior parent;

  @override
  bool shouldNotify(_ScrollBehavior oldDelegate) =>
      oldDelegate.parent != parent;

  @override
  Set<PointerDeviceKind> get dragDevices => parent.dragDevices;
  @override
  Set<LogicalKeyboardKey> get pointerAxisModifiers =>
      parent.pointerAxisModifiers;
  @override
  TargetPlatform getPlatform(BuildContext context) =>
      parent.getPlatform(context);
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      parent.getScrollPhysics(context);
  @override
  MultitouchDragStrategy getMultitouchDragStrategy(BuildContext context) =>
      parent.getMultitouchDragStrategy(context);
  @override
  GestureVelocityTrackerBuilder velocityTrackerBuilder(BuildContext context) =>
      parent.velocityTrackerBuilder(context);
  @override
  ScrollViewKeyboardDismissBehavior getKeyboardDismissBehavior(
    BuildContext context,
  ) => parent.getKeyboardDismissBehavior(context);
  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => parent.buildOverscrollIndicator(context, child, details);

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return Builder(
      builder: (context) {
        final settings = context
            .dependOnInheritedWidgetOfExactType<_Style>()!
            .settings;
        final theme = Theme.of(context);
        final viewport = _Edges(
          settings: settings,
          direction: details.direction,
          child: ScrollConfiguration(behavior: parent, child: child),
        );
        if (!settings.scrollbar) return viewport;
        return _CapsuleScrollbar(
          controller: details.controller,
          thickness: settings.thickness,
          thumbVisibility: settings.persistent,
          thumbColor: Color.lerp(
            theme.textColorSecondary,
            theme.surfacePrimary,
            .25,
          )!,
          activeColor: theme.accentColor,
          shape: _Capsule(theme.brightness),
          fadeDuration: PunkMotion.duration(context),
          child: viewport,
        );
      },
    );
  }
}

class _Edges extends StatefulWidget {
  const _Edges({
    required this.settings,
    required this.direction,
    required this.child,
  });
  final _Settings settings;
  final AxisDirection direction;
  final Widget child;

  @override
  State<_Edges> createState() => _EdgesState();
}

class _EdgesState extends State<_Edges> with TickerProviderStateMixin {
  late final _leading = AnimationController(vsync: this);
  late final _trailing = AnimationController(vsync: this);
  bool _initialized = false;
  late Duration _duration;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _duration = PunkMotion.duration(context);
    if (_duration == Duration.zero) {
      for (final edge in [_leading, _trailing]) {
        edge.value = edge.isForwardOrCompleted ? 1 : 0;
      }
    }
  }

  void _update(AnimationController edge, bool show) {
    if (!_initialized || _duration == Duration.zero) {
      final value = show ? 1.0 : 0.0;
      if (edge.value != value || edge.isAnimating) edge.value = value;
    } else if (show != edge.isForwardOrCompleted) {
      edge.duration = _duration;
      if (show) {
        edge.forward();
      } else {
        edge.reverse();
      }
    }
  }

  // Metrics also change when the window resizes, a filter changes the count
  // or the last item is removed without any scrolling gesture.
  void _sync(ScrollMetrics metrics, int depth) {
    if (depth != 0 || metrics.axisDirection != widget.direction) return;
    _update(_leading, metrics.extentBefore > 0);
    _update(_trailing, metrics.extentAfter > 0);
    _initialized = true;
  }

  @override
  void dispose() {
    _leading.dispose();
    _trailing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final options = widget.settings;
    final reverse = axisDirectionIsReversed(widget.direction);
    final base = options.background ?? theme.surfacePrimary;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (event) {
        _sync(event.metrics, event.depth);
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (event) {
          _sync(event.metrics, event.depth);
          return false;
        },
        child: CustomPaint(
          foregroundPainter: _EdgePainter(
            first: reverse ? _trailing : _leading,
            last: reverse ? _leading : _trailing,
            axis: axisDirectionToAxis(widget.direction),
            base: base,
            extent: options.extent,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Only two short strips repaint during a transition. No offscreen buffer
/// or opacity layer is required for the scrolling contents.
class _EdgePainter extends CustomPainter {
  _EdgePainter({
    required this.first,
    required this.last,
    required this.axis,
    required this.base,
    required this.extent,
  }) : super(repaint: Listenable.merge([first, last]));
  final Animation<double> first;
  final Animation<double> last;
  final Axis axis;
  final Color base;
  final double extent;

  @override
  bool hitTest(Offset position) => false;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final vertical = axis == Axis.vertical;
    final length = vertical ? size.height : size.width;
    final depth = math.min(extent, length * .22);
    void fade(double value, {required bool start}) {
      if (value == 0 || depth == 0) return;
      final origin = start ? 0.0 : length - depth;
      final rect = vertical
          ? Rect.fromLTWH(0, origin, size.width, depth)
          : Rect.fromLTWH(origin, 0, depth, size.height);
      final direction = vertical ? Alignment.topCenter : Alignment.centerLeft;
      final strength = Curves.easeOutCubic.transform(value);
      final gradient = LinearGradient(
        begin: start ? direction : -direction,
        end: start ? -direction : direction,
        colors: [
          for (final stop in const [1.0, .85, .35, 0.0])
            base.withValues(alpha: strength * stop),
        ],
        stops: const [0, .22, .60, 1],
      );
      canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
    }

    fade(first.value, start: true);
    fade(last.value, start: false);
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      old.first != first ||
      old.last != last ||
      old.axis != axis ||
      old.base != base ||
      old.extent != extent;
}

class _CapsuleScrollbar extends RawScrollbar {
  const _CapsuleScrollbar({
    required super.controller,
    required super.thickness,
    required super.thumbVisibility,
    required super.thumbColor,
    required this.activeColor,
    required super.shape,
    required super.fadeDuration,
    required super.child,
  }) : super(mainAxisMargin: 4, crossAxisMargin: 2, interactive: true);

  final Color activeColor;

  @override
  RawScrollbarState<_CapsuleScrollbar> createState() => _CapsuleState();
}

class _CapsuleState extends RawScrollbarState<_CapsuleScrollbar> {
  void _updateColor() {
    final states = cursorStates;
    scrollbarPainter.color = states.contains(WidgetState.dragged)
        ? widget.activeColor
        : states.contains(WidgetState.hovered)
        ? Color.lerp(widget.thumbColor, widget.activeColor, .72)!
        : widget.thumbColor!;
  }

  @override
  void updateScrollbarPainter() {
    super.updateScrollbarPainter();
    _updateColor();
  }

  @override
  void updateMouseCursor() {
    super.updateMouseCursor();
    _updateColor();
  }
}

/// The framework still lays out, fades, drags and hit-tests the thumb.
class _Capsule extends StadiumBorder {
  const _Capsule(this.brightness);
  final Brightness brightness;

  @override
  void paintInterior(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    TextDirection? textDirection,
  }) {
    if (rect.isEmpty) return;
    final body = RRect.fromRectAndRadius(
      rect,
      Radius.circular(rect.shortestSide / 2),
    );
    final lighting = PunkLighting.of(brightness);
    final color = paint.color;
    final shadow = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.35);
    for (final (offset, shade) in [
      (-1.0, lighting.highlight),
      (1.0, lighting.shadow),
    ]) {
      shadow.color = shade.withValues(alpha: shade.a * color.a);
      canvas.drawRRect(body.shift(Offset(offset, offset)), shadow);
    }
    final across = rect.height >= rect.width
        ? Alignment.centerLeft
        : Alignment.topCenter;
    final gradient = LinearGradient(
      begin: across,
      end: -across,
      colors: [
        Color.lerp(color, Colors.white.withValues(alpha: color.a), .32)!,
        color,
        Color.lerp(color, Colors.black.withValues(alpha: color.a), .13)!,
      ],
    );
    canvas.drawRRect(body, Paint()..shader = gradient.createShader(rect));
  }

  @override
  bool operator ==(Object other) =>
      other is _Capsule && brightness == other.brightness;
  @override
  int get hashCode => Object.hash(_Capsule, brightness);
}
