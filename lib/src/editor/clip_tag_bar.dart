import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/themes.dart';

class ClipTagBar extends StatelessWidget {
  const ClipTagBar({super.key, required this.tags, required this.onEdit});

  final List<String> tags;
  final VoidCallback? onEdit;

  static const _corners = BorderRadius.only(
    topRight: Radius.circular(7),
    bottomLeft: Radius.circular(7),
  );
  static const _chipPadding = EdgeInsets.symmetric(horizontal: 8, vertical: 2);
  static const _labelStyle = TextStyle(
    fontSize: 12,
    height: 1.35,
    fontWeight: FontWeight.w600,
  );
  static const _gap = SizedBox(width: 6);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (tags.isNotEmpty) ...[
          Flexible(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: {
                  ...ScrollConfiguration.of(context).dragDevices,
                  PointerDeviceKind.mouse,
                },
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, tag) in tags.indexed) ...[
                      if (index > 0) _gap,
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 190),
                        child: _buildChip(context, tag),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          _gap,
        ],
        Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          child: _buildChip(
            context,
            tags.isEmpty ? l10n.clipTagsAdd : l10n.clipTagsEdit,
            editable: true,
          ),
        ),
      ],
    );
  }

  Widget _buildChip(
    BuildContext context,
    String label, {
    bool editable = false,
  }) {
    final theme = Theme.of(context);
    final labelColor = !editable
        ? theme.textColorPrimary
        : onEdit == null
        ? theme.textColorDisabled
        : theme.accentColor;
    final shape = BeveledRectangleBorder(
      borderRadius: _corners,
      side: BorderSide(
        color: editable ? labelColor.withValues(alpha: 0.6) : theme.border,
      ),
    );
    final style = DefaultTextStyle.of(context).style.merge(_labelStyle);
    final text = Padding(
      padding: _chipPadding,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style.copyWith(color: labelColor),
        strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
      ),
    );
    return Material(
      color: editable ? theme.accentSubtle : theme.surfaceTertiary,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: editable
          ? Semantics(
              button: true,
              enabled: onEdit != null,
              child: InkWell(customBorder: shape, onTap: onEdit, child: text),
            )
          : text,
    );
  }
}
