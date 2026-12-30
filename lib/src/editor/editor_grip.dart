import 'package:material_ui/material_ui.dart';

/// Gives drag handles hover and press feedback without competing with the
/// editor's existing gesture recognizers or moving their hit targets.
class EditorGrip extends StatefulWidget {
  const EditorGrip({
    super.key,
    required this.cursor,
    required this.builder,
    this.enabled = true,
  });

  final MouseCursor cursor;
  final Widget Function(bool hovered, bool pressed) builder;
  final bool enabled;

  @override
  State<EditorGrip> createState() => _EditorGripState();
}

class _EditorGripState extends State<EditorGrip> {
  bool _hovered = false;
  int? _pointer;

  @override
  void didUpdateWidget(EditorGrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _pointer = null;
  }

  void _release(PointerEvent event) {
    // A tool can be dismissed before its pointer is released.
    if (mounted && event.pointer == _pointer) setState(() => _pointer = null);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: widget.enabled ? widget.cursor : MouseCursor.defer,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (widget.enabled && event.buttons == 1 && _pointer == null) {
          setState(() => _pointer = event.pointer);
        }
      },
      onPointerCancel: _release,
      onPointerUp: _release,
      child: widget.builder(widget.enabled && _hovered, _pointer != null),
    ),
  );
}
