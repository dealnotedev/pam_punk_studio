import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/themes.dart';
import '../../export/export_toggle.dart';
import 'caption.dart';

enum _PaintTarget { fill, outline, background }

class CaptionColors extends StatefulWidget {
  const CaptionColors({
    super.key,
    required this.layer,
    required this.onChanged,
    required this.slider,
  });

  final Caption layer;
  final ValueChanged<Caption> onChanged;
  final Widget Function(
    String label, {
    required double value,
    required Caption Function(double) onChanged,
    double max,
    String suffix,
  })
  slider;

  @override
  State<CaptionColors> createState() => _CaptionColorsState();
}

class _CaptionColorsState extends State<CaptionColors> {
  static const _palette = [
    Color(0xffffffff),
    Color(0xff000000),
    Color(0xffd6fa58),
    Color(0xffffb72b),
    Color(0xffff524f),
    Color(0xffff68bc),
    Color(0xffa58aff),
    Color(0xff56e6ff),
  ];
  var _target = _PaintTarget.fill;
  Caption get _layer => widget.layer;
  Color? get _color => switch (_target) {
    _PaintTarget.fill => _layer.color,
    _PaintTarget.outline => _layer.strokeColor,
    _PaintTarget.background when _layer.background.a == 0 => null,
    _PaintTarget.background => _layer.background.withValues(alpha: 1),
  };

  // Picking a color for an invisible outline or background enables it.
  void _paint(Color color) {
    widget.onChanged(switch (_target) {
      _PaintTarget.fill => _layer.copyWith(color: color),
      _PaintTarget.outline => _layer.copyWith(
        strokeColor: color,
        strokeWidth: _layer.strokeWidth == 0 ? 4 : _layer.strokeWidth,
      ),
      _PaintTarget.background => _layer.copyWith(
        background: _layer.background.a == 0
            ? color
            : color.withValues(alpha: _layer.background.a),
      ),
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final stacked =
                constraints.maxWidth <
                MediaQuery.textScalerOf(context).scale(300);
            return ExportToggle(
              label: l10n.captionStyle,
              axis: stacked ? Axis.vertical : Axis.horizontal,
              options: [
                for (final (target, label, icon) in [
                  (_PaintTarget.fill, l10n.captionFill, PunkGlyph.text),
                  (
                    _PaintTarget.outline,
                    l10n.captionStroke,
                    PunkGlyph.frameSquare,
                  ),
                  (
                    _PaintTarget.background,
                    l10n.captionBackground,
                    PunkGlyph.layers,
                  ),
                ])
                  ExportToggleOption(
                    dense: true,
                    icon: icon,
                    selected: _target == target,
                    label: label,
                    onTap: () => setState(() => _target = target),
                  ),
              ],
            );
          },
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final hex = _HexField(
              key: ValueKey((_layer.id, _target)),
              color: _color,
              onChanged: _paint,
            );
            final swatches = Row(
              spacing: 4,
              children: [
                for (final color in _palette)
                  Expanded(child: _swatch(context, color, _color == color)),
              ],
            );
            return constraints.maxWidth <
                    204 + MediaQuery.textScalerOf(context).scale(108)
                ? Column(spacing: 8, children: [swatches, hex])
                : Row(
                    spacing: 8,
                    children: [
                      Expanded(child: swatches),
                      SizedBox(width: 108, child: hex),
                    ],
                  );
          },
        ),
        if (_target == _PaintTarget.outline)
          widget.slider(
            l10n.captionStrokeWidth,
            value: _layer.strokeWidth,
            max: 20,
            onChanged: (v) => _layer.copyWith(strokeWidth: v),
          ),
        if (_target == _PaintTarget.background)
          widget.slider(
            l10n.captionOpacity,
            value: _layer.background.a * 100,
            suffix: '%',
            onChanged: (v) => _layer.copyWith(
              background: _layer.background.withValues(alpha: v / 100),
            ),
          ),
      ],
    );
  }

  Widget _swatch(BuildContext context, Color color, bool selected) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Tooltip(
        message: '#${_hex(color)}',
        child: Material(
          color: color,
          clipBehavior: Clip.antiAlias,
          shape: BeveledRectangleBorder(
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(5),
              bottomLeft: Radius.circular(5),
            ),
            side: BorderSide(
              color: selected ? theme.accentColor : theme.border,
              width: selected ? 2 : .5,
            ),
          ),
          child: InkWell(
            onTap: () => _paint(color),
            child: SizedBox(
              height: 30,
              child: selected
                  ? Center(
                      child: PunkIcon(
                        PunkGlyph.check,
                        size: 18,
                        color: color.computeLuminance() > .32
                            ? Colors.black
                            : Colors.white,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

String _hex(Color? color) => color == null
    ? ''
    : (color.toARGB32() & 0xffffff)
          .toRadixString(16)
          .padLeft(6, '0')
          .toUpperCase();

class _HexField extends StatefulWidget {
  const _HexField({super.key, required this.color, required this.onChanged});

  final Color? color;
  final ValueChanged<Color> onChanged;

  @override
  State<_HexField> createState() => _HexFieldState();
}

class _HexFieldState extends State<_HexField> {
  late final _controller = TextEditingController(text: _hex(widget.color));
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(_HexField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.color != oldWidget.color &&
        _controller.text.toUpperCase() != _hex(widget.color)) {
      _controller.text = _hex(widget.color);
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (_focus.hasFocus) {
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    } else {
      _controller.text = _hex(widget.color);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = context.l10n.captionHexColor;
    return Semantics(
      label: label,
      child: DefaultTextEditingShortcuts(
        child: TextField(
          controller: _controller,
          focusNode: _focus,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[a-fA-F0-9]')),
            LengthLimitingTextInputFormatter(6),
          ],
          onChanged: (text) {
            if (text.length == 6) {
              widget.onChanged(Color(0xff000000 | int.parse(text, radix: 16)));
            }
          },
          decoration: InputDecoration(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 8,
            ),
            prefix: Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.color,
                  border: Border.all(color: Theme.of(context).border),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: const SizedBox.square(dimension: 12),
              ),
            ),
            hintText: widget.color == null ? context.l10n.captionNone : label,
          ),
        ),
      ),
    );
  }
}
