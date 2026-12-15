import 'package:material_ui/material_ui.dart';

/// Plays once on pointer entry without blocking the window drag area.
class TitleBarHover extends StatefulWidget {
  const TitleBarHover({
    super.key,
    required this.duration,
    required this.builder,
  });

  final Duration duration;
  final Widget Function(Animation<double> progress) builder;

  @override
  State<TitleBarHover> createState() => _TitleBarHoverState();
}

class _TitleBarHoverState extends State<TitleBarHover>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion && _controller.isAnimating) _controller.reset();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      onEnter: (_) {
        if (_reduceMotion || _controller.isAnimating) return;
        _controller.duration = widget.duration;
        _controller.forward(from: 0);
      },
      child: widget.builder(_controller),
    );
  }
}
