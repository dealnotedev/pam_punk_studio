import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import 'buttons.dart';
import 'themes.dart';

Future<bool> confirmPunkAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  PunkDialogItem? item,
  bool destructive = false,
}) async =>
    await showPunkChoice(
      context,
      title: title,
      message: message,
      item: item,
      actions: {true: action},
      destructive: destructive,
    ) ==
    true;

/// The last choice is primary unless cancelling is the safest action.
Future<T?> showPunkChoice<T>(
  BuildContext context, {
  required String title,
  required String message,
  required Map<T, String> actions,
  PunkDialogItem? item,
  bool destructive = false,
}) => showDialog<T>(
  context: context,
  builder: (context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
    },
    child: PunkDialog(
      title: title,
      actions: [
        CustomButton(
          text: MaterialLocalizations.of(context).cancelButtonLabel,
          style: destructive
              ? CustomButtonStyle.primary
              : CustomButtonStyle.accent,
          onTap: () => Navigator.pop(context),
        ),
        for (final entry in actions.entries)
          CustomButton(
            text: entry.value,
            style: !destructive && entry.key == actions.keys.last
                ? CustomButtonStyle.primary
                : CustomButtonStyle.accent,
            onTap: () => Navigator.pop(context, entry.key),
          ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (item != null) ...[item, const Gap(12)],
          Text(
            message,
            style: TextStyle(
              color: Theme.of(context).textColorSecondary,
              fontSize: 14,
              height: 1.4,
            ),
          ),
        ],
      ),
    ),
  ),
);

class PunkDialog extends StatelessWidget {
  const PunkDialog({
    super.key,
    required this.title,
    required this.child,
    required this.actions,
    this.maxWidth = 432,
    this.reservedHeight,
    this.scrollable = true,
  });

  final String title;
  final Widget child;
  final List<CustomButton> actions;
  final double maxWidth;

  /// Keep the top edge still while a search changes the number of results.
  final double? reservedHeight;

  /// Set to false for a list that manages its own scrolling.
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const contentPadding = EdgeInsets.fromLTRB(24, 22, 24, 12);
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          namesRoute: true,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w700,
              color: theme.textColorPrimary,
            ),
          ),
        ),
        const Gap(18),
        if (scrollable) child else Flexible(child: child),
      ],
    );
    return PunkDialogSurface(
      maxWidth: maxWidth,
      reservedHeight: reservedHeight,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: scrollable
                ? PunkScrollView(
                    child: SingleChildScrollView(
                      padding: contentPadding,
                      child: content,
                    ),
                  )
                : Padding(padding: contentPadding, child: content),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: _DialogActions(actions),
          ),
        ],
      ),
    );
  }
}

/// The shared dialog frame, including for lists that reach the side edges.
class PunkDialogSurface extends StatelessWidget {
  const PunkDialogSurface({
    super.key,
    required this.maxWidth,
    required this.child,
    this.reservedHeight,
  });

  final double maxWidth;
  final Widget child;
  final double? reservedHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const inset = EdgeInsets.all(16);
    final dialog = Dialog(
      alignment: reservedHeight == null
          ? Alignment.center
          : Alignment.topCenter,
      insetPadding: inset,
      constraints: BoxConstraints(maxWidth: maxWidth),
      clipBehavior: Clip.antiAlias,
      elevation: 18,
      surfaceTintColor: Colors.transparent,
      shadowColor: theme.dark
          ? Colors.black.withValues(alpha: .68)
          : theme.textColorPrimary.withValues(alpha: 0.35),
      backgroundColor: theme.surfaceSecondary,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
      ),
      child: child,
    );
    if (reservedHeight == null) return dialog;
    return Center(
      child: SizedBox(height: reservedHeight! + inset.vertical, child: dialog),
    );
  }
}

/// Keep the actions equally wide and stack them before a label gets clipped.
class _DialogActions extends StatelessWidget {
  const _DialogActions(this.actions);

  final List<CustomButton> actions;

  @override
  Widget build(BuildContext context) {
    assert(actions.isNotEmpty);
    if (actions.length == 1) return actions.single;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0;
        final width = (box.maxWidth + gap) / actions.length - gap;
        final style = DefaultTextStyle.of(context).style.copyWith(
          fontSize: CustomButton.labelSize,
          fontWeight: FontWeight.w800,
        );
        final stack = actions.any((action) {
          final labelWidth = TextPainter.computeWidth(
            text: TextSpan(text: action.text, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          );
          return labelWidth + 32 > width;
        });
        return Flex(
          direction: stack ? Axis.vertical : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: stack
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.center,
          children: [
            for (final (index, action) in actions.indexed) ...[
              if (index > 0) Gap(stack ? 8 : gap),
              if (stack) action else Expanded(child: action),
            ],
          ],
        );
      },
    );
  }
}

/// A named item in a confirmation, or a selectable result in a picker.
class PunkDialogItem extends StatelessWidget {
  const PunkDialogItem({
    super.key,
    required this.icon,
    required this.label,
    this.subtitle,
    this.onTap,
  });

  final PunkGlyph icon;
  final String label;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          PunkIcon(icon, size: 24, color: theme.accentColor),
          const Gap(12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                    height: 1.35,
                    color: theme.textColorPrimary,
                  ),
                ),
                if (subtitle case final text?) ...[
                  const Gap(3),
                  Text(
                    text,
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.textColorSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) {
      return PunkSurface(depth: PunkDepth.inset, child: content);
    }
    return Semantics(
      button: true,
      child: PunkAction(depth: PunkDepth.flat, onTap: onTap, child: content),
    );
  }
}
