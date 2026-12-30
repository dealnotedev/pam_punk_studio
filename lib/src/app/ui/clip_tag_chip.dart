import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../catalog/clip_tags.dart';
import 'ripple_icon.dart';
import 'themes.dart';

class ClipTagChip extends StatelessWidget {
  const ClipTagChip({super.key, required this.label, VoidCallback? onTap})
    : _isAction = false,
      _onPressed = onTap,
      _removeLabel = null;

  const ClipTagChip.removable({
    super.key,
    required this.label,
    required String this._removeLabel,
    required VoidCallback? onRemove,
  }) : _isAction = false,
       _onPressed = onRemove;

  const ClipTagChip.action({
    super.key,
    required this.label,
    required VoidCallback? onTap,
  }) : _isAction = true,
       _onPressed = onTap,
       _removeLabel = null;

  final String label;
  final bool _isAction;
  final VoidCallback? _onPressed;
  final String? _removeLabel;

  static const _radius = 7.0;
  static const _padding = EdgeInsets.symmetric(horizontal: 10, vertical: 3);
  static const _labelStyle = TextStyle(
    fontSize: 12,
    height: 1.3,
    fontWeight: FontWeight.w700,
    letterSpacing: .1,
  );
  static const _palette = [
    Color(0xFFEC7FA7),
    Color(0xFFEE7A72),
    Color(0xFFEAA06F),
    Color(0xFFF0C35E),
    Color(0xFFC6D86D),
    Color(0xFF8ACD78),
    Color(0xFF60CCA5),
    Color(0xFF61CBCF),
    Color(0xFF68B8F0),
    Color(0xFF8A9BEF),
    Color(0xFFAC8CF2),
    Color(0xFFD38AEB),
    Color(0xFFE58BBE),
  ];

  static Color _swatchFor(String tag) {
    // Hash the normalized name so a tag keeps its color across views.
    var hash = 0x811C9DC5;
    for (final unit in clipTagKey(tag).codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
    }
    return _palette[hash % _palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final removeLabel = _removeLabel;
    final enabled = _onPressed != null;
    final Color labelColor;
    final Color background;
    if (_isAction) {
      labelColor = enabled ? theme.accentColor : theme.textColorDisabled;
      background = theme.accentSubtle;
    } else {
      final swatch = _swatchFor(label);
      // Keep the name darker than its tint in light mode and lighter in dark.
      labelColor = Color.lerp(
        theme.textColorPrimary,
        swatch,
        theme.dark ? .72 : .35,
      )!;
      background = Color.lerp(
        theme.surfacePrimary,
        swatch,
        theme.dark ? .17 : .20,
      )!;
    }
    final style = DefaultTextStyle.of(context).style.merge(_labelStyle);
    final text = Padding(
      padding: removeLabel == null ? _padding : _padding.copyWith(right: 3),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style.copyWith(color: labelColor),
        strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
      ),
    );

    if (_isAction || (enabled && removeLabel == null)) {
      return Semantics(
        button: true,
        enabled: enabled,
        child: PunkAction(
          depth: PunkDepth.flat,
          color: background,
          radius: _radius,
          onTap: _onPressed,
          child: text,
        ),
      );
    }
    final Widget content;
    if (removeLabel != null) {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: text),
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: Semantics(
              label: removeLabel,
              child: RippleIcon(
                size: 14,
                padding: 3,
                onTap: _onPressed,
                iconWidget: PunkIcon(
                  PunkGlyph.close,
                  size: 14,
                  color: labelColor,
                ),
              ),
            ),
          ),
        ],
      );
    } else {
      content = text;
    }
    return Material(
      color: background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(_radius)),
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}
