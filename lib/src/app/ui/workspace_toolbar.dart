import 'dart:math' as math;

import 'package:flutter/rendering.dart' show PipelineOwner, RenderProxyBox;
import 'package:material_ui/material_ui.dart';

import 'themes.dart';

class WorkspaceToolbarGroup extends StatefulWidget {
  const WorkspaceToolbarGroup({
    super.key,
    required this.enabled,
    required this.child,
  });

  final bool enabled;
  final Widget child;

  @override
  State<WorkspaceToolbarGroup> createState() => _WorkspaceToolbarGroupState();
}

class _WorkspaceToolbarGroupState extends State<WorkspaceToolbarGroup> {
  final _alignment = _ToolbarAlignment();

  @override
  void dispose() {
    _alignment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _WorkspaceToolbarScope(
    notifier: widget.enabled ? _alignment : null,
    child: widget.child,
  );
}

class _WorkspaceToolbarScope extends InheritedNotifier<_ToolbarAlignment> {
  const _WorkspaceToolbarScope({required super.notifier, required super.child});
}

class WorkspaceToolbar extends StatelessWidget {
  const WorkspaceToolbar({super.key, required this.child});

  static const startPadding = 16.0;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final alignment = context
        .dependOnInheritedWidgetOfExactType<_WorkspaceToolbarScope>()
        ?.notifier;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.surfaceSecondary,
        border: Border(
          bottom: BorderSide(color: theme.dividerColor, width: 0.5),
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: alignment?.value ?? 0),
        // Align keeps the measured content loose under the shared minimum.
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: 1,
          heightFactor: 1,
          child: _MeasureToolbar(
            alignment: alignment,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  startPadding,
                  8,
                  12,
                  8,
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarAlignment extends ValueNotifier<double> {
  _ToolbarAlignment() : super(0);

  final _heights = <_RenderToolbarMeasure, double>{};
  bool _updateScheduled = false;
  bool _disposed = false;

  void setHeight(_RenderToolbarMeasure toolbar, double height) {
    if (_disposed || _heights[toolbar] == height) return;
    _heights[toolbar] = height;
    _scheduleUpdate();
  }

  void remove(_RenderToolbarMeasure toolbar) {
    if (_heights.remove(toolbar) != null) _scheduleUpdate();
  }

  void _scheduleUpdate() {
    if (_updateScheduled) return;
    _updateScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _updateScheduled = false;
      if (!_disposed) value = _heights.values.fold(0.0, math.max);
    });
    binding.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    _heights.clear();
    super.dispose();
  }
}

class _MeasureToolbar extends SingleChildRenderObjectWidget {
  const _MeasureToolbar({required this.alignment, required super.child});

  final _ToolbarAlignment? alignment;

  @override
  _RenderToolbarMeasure createRenderObject(BuildContext context) =>
      _RenderToolbarMeasure(alignment);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderToolbarMeasure renderObject,
  ) {
    renderObject.alignment = alignment;
  }
}

class _RenderToolbarMeasure extends RenderProxyBox {
  _RenderToolbarMeasure(this._alignment);

  _ToolbarAlignment? _alignment;
  double? _height;

  set alignment(_ToolbarAlignment? alignment) {
    if (identical(_alignment, alignment)) return;
    _alignment?.remove(this);
    _alignment = alignment;
    if (attached) _reportHeight();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _reportHeight();
  }

  @override
  void detach() {
    _alignment?.remove(this);
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    _height = size.height;
    _reportHeight();
  }

  void _reportHeight() {
    if (_height case final height?) _alignment?.setHeight(this, height);
  }
}
