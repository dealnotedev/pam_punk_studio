import 'package:material_ui/material_ui.dart';

/// Enter a newly opened panel while respecting its preferred initial focus.
/// Keep Tab traversal connected to the rest of the editor.
class PanelFocus extends StatefulWidget {
  const PanelFocus({super.key, required this.child, this.open = true});

  final Widget child;
  final bool open;

  @override
  State<PanelFocus> createState() => _PanelFocusState();
}

class _PanelFocusState extends State<PanelFocus> {
  final _scope = FocusScopeNode(
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  FocusNode? _previous;

  @override
  void initState() {
    super.initState();
    if (widget.open) _enter();
  }

  @override
  void didUpdateWidget(PanelFocus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open == widget.open) return;
    if (widget.open) {
      _enter();
    } else {
      _leave();
    }
  }

  void _enter() {
    _previous = primaryFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !widget.open ||
          _scope.hasFocus ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final first = _scope.traversalDescendants.firstOrNull;
      if (first == null || _scope.focusedChild != null) {
        _scope.requestFocus();
      } else {
        // Let any autofocus queued by the panel take priority.
        _scope.autofocus(first);
      }
    });
  }

  void _leave() {
    final target = _previous;
    _previous = null;
    if (target == null || !_scope.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final owner = target.context;
      if (owner != null &&
          owner.mounted &&
          target.canRequestFocus &&
          ModalRoute.isCurrentOf(owner) != false) {
        target.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _leave();
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusScope(
    node: _scope,
    canRequestFocus: widget.open,
    child: widget.child,
  );
}
