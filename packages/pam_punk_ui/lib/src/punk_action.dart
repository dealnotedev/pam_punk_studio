import 'package:material_ui/material_ui.dart';

import 'punk_surface.dart';

/// Standard keyboard, pointer, focus and semantics handling with physical
/// feedback instead of ink. Selection lives with the caller.
class PunkAction extends StatefulWidget {
  const PunkAction({
    super.key,
    required this.onTap,
    required this.child,
    this.depth = PunkDepth.raised,
    this.radius = 12,
    this.color,
    this.hoverColor,
    this.selected = false,
    this.padding,
    this.focusNode,
    this.autofocus = false,
    this.canRequestFocus = true,
    this.onHover,
    this.onFocusChange,
    this.excludeFromSemantics = false,
    this.borderRadius,
    this.mouseCursor,
    this.onLongPress,
    this.onSecondaryTap,
    this.statesController,
  });

  final VoidCallback? onTap;
  final Widget child;
  final PunkDepth depth;
  final double radius;
  final BorderRadius? borderRadius;
  final Color? color;
  final Color? hoverColor;
  final bool selected;
  final EdgeInsetsGeometry? padding;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool canRequestFocus;
  final ValueChanged<bool>? onHover;
  final ValueChanged<bool>? onFocusChange;
  final bool excludeFromSemantics;
  final MouseCursor? mouseCursor;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final WidgetStatesController? statesController;

  @override
  State<PunkAction> createState() => _PunkActionState();
}

class _PunkActionState extends State<PunkAction> {
  WidgetStatesController? _owned;
  WidgetStatesController get _states =>
      widget.statesController ?? (_owned ??= WidgetStatesController());

  @override
  void dispose() {
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final corners = widget.borderRadius ?? BorderRadius.circular(widget.radius);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        statesController: _states,
        borderRadius: corners,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onSecondaryTap: widget.onSecondaryTap,
        onHover: widget.onHover,
        onFocusChange: widget.onFocusChange,
        excludeFromSemantics: widget.excludeFromSemantics,
        focusNode: widget.focusNode,
        canRequestFocus: widget.canRequestFocus,
        autofocus: widget.autofocus,
        mouseCursor: widget.mouseCursor,
        splashFactory: NoSplash.splashFactory,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        child: ValueListenableBuilder(
          valueListenable: _states,
          child: widget.child,
          builder: (context, states, child) {
            final enabled = !states.contains(WidgetState.disabled);
            final hover = enabled && states.contains(WidgetState.hovered);
            final pressed = enabled && states.contains(WidgetState.pressed);
            final depth = pressed || widget.selected
                ? PunkDepth.pressed
                : !enabled && widget.depth == PunkDepth.raised
                ? PunkDepth.flat
                : widget.depth;
            return PunkSurface(
              depth: depth,
              borderRadius: corners,
              color: hover && !pressed
                  ? widget.hoverColor ?? widget.color
                  : widget.color,
              hovered: hover,
              pressing: pressed,
              focused:
                  enabled && !hover && states.contains(WidgetState.focused),
              padding: widget.padding,
              child: child!,
            );
          },
        ),
      ),
    );
  }
}
