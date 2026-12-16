import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/menu.dart';
import '../app/ui/punk_text_field.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import 'project_dialogs.dart';
import 'text/caption.dart';
import 'text/caption_controller.dart';

enum _Action { inspect, rename, ungroup, remove }

Future<void> confirmGroupRemoval(
  BuildContext context,
  CaptionController controller,
) async {
  final group = controller.selectedGroup;
  if (!controller.ready || group.isEmpty) return;
  final layers = controller.layers;
  final selected = controller.selected;
  final l10n = context.l10n;
  final confirmed = await confirmProjectAction(
    context,
    title: l10n.groupRemoveTitle,
    message: l10n.groupRemoveInfo(group.first.groupName!, group.length),
    action: l10n.groupRemoveAll,
  );
  // The catalog or timeline may have changed while the dialog was open.
  if (confirmed &&
      context.mounted &&
      controller.ready &&
      identical(layers, controller.layers) &&
      identical(selected, controller.selected)) {
    controller.removeGroup();
  }
}

class GroupActions extends StatelessWidget {
  const GroupActions({
    super.key,
    required this.controller,
    required this.checked,
    required this.onClear,
    required this.onInspectGroup,
    required this.compact,
  });

  final CaptionController controller;
  final Set<int> checked;
  final VoidCallback onClear;
  final VoidCallback onInspectGroup;
  final bool compact;

  String _defaultName(String base) {
    final names = controller.layers.map((l) => l.groupName).toSet();
    var number = 1;
    while (names.contains('$base $number')) {
      number++;
    }
    return '$base $number';
  }

  Future<void> _nameGroup(BuildContext context, {Caption? member}) async {
    final ids = checked.toSet();
    final l10n = context.l10n;
    final initial = member?.groupName ?? _defaultName(l10n.layerGroup);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _NameDialog(
        initial: initial,
        action: member == null ? l10n.layerGroupCreate : l10n.layerGroupRename,
      ),
    );
    if (!context.mounted || name == null) return;
    if (member != null) {
      if (controller.selected?.groupId == member.groupId) {
        controller.renameGroup(name);
      }
    } else if (controller.groupLayers(ids, name)) {
      onClear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final member = controller.selected;
    if (checked.isEmpty && member?.groupId == null) {
      return const SizedBox.shrink();
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? 112 : 178, maxHeight: 36),
      child: checked.isEmpty ? _menu(context, member!) : _selection(context),
    );
  }

  Widget _selection(BuildContext context) {
    final l10n = context.l10n;
    final ready = checked.length >= 2;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Flexible(
          child: CustomButton(
            text: compact
                ? '${checked.length}'
                : '${l10n.layerGroup} (${checked.length})',
            style: CustomButtonStyle.secondary,
            prefixIcon: PunkGlyph.layers,
            tooltip: compact
                ? (ready ? l10n.layerGroupCreate : l10n.layerGroupHint)
                : null,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            onTap: ready ? () => _nameGroup(context) : null,
          ),
        ),
        RippleIcon(
          iconWidget: const PunkIcon(PunkGlyph.close, size: 16),
          size: 16,
          tooltip: l10n.funSelectNone,
          onTap: onClear,
        ),
      ],
    );
  }

  Widget _menu(BuildContext context, Caption member) {
    final l10n = context.l10n;
    return PunkMenu<_Action>(
      label: l10n.layerGroup,
      icon: PunkGlyph.layers,
      tooltip: member.groupName,
      inline: compact,
      items: [
        PunkMenuItem(
          value: _Action.inspect,
          label: l10n.layerGroupEdit,
          icon: PunkGlyph.fun,
        ),
        PunkMenuItem(
          value: _Action.rename,
          label: l10n.layerGroupRename,
          icon: PunkGlyph.edit,
        ),
        PunkMenuItem(
          value: _Action.ungroup,
          label: l10n.funUngroup,
          icon: PunkGlyph.ungroup,
        ),
        PunkMenuItem(
          value: _Action.remove,
          label: l10n.funRemove,
          icon: PunkGlyph.delete,
          destructive: true,
        ),
      ],
      onSelected: (action) {
        switch (action) {
          case _Action.inspect:
            onInspectGroup();
          case _Action.rename:
            _nameGroup(context, member: member);
          case _Action.ungroup:
            controller.ungroup();
          case _Action.remove:
            confirmGroupRemoval(context, controller);
        }
      },
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial, required this.action});

  final String initial;
  final String action;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _focus = FocusNode();
  late final _name = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      backgroundColor: theme.surfaceSecondary,
      shape: BeveledRectangleBorder(
        side: BorderSide(color: theme.border),
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(12),
          bottomLeft: Radius.circular(12),
        ),
      ),
      insetPadding: const EdgeInsets.all(16),
      scrollable: true,
      content: SizedBox(
        width: 320,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(
              LogicalKeyboardKey.enter,
              includeRepeats: false,
            ): _submit,
            const SingleActivator(
              LogicalKeyboardKey.numpadEnter,
              includeRepeats: false,
            ): _submit,
          },
          child: PunkTextField(
            label: context.l10n.layerGroupName,
            controller: _name,
            focusNode: _focus,
            maxCharacters: Caption.maxLength,
            onChanged: (_) => setState(() {}),
          ),
        ),
      ),
      actions: [
        CustomButton(
          text: MaterialLocalizations.of(context).cancelButtonLabel,
          style: CustomButtonStyle.secondary,
          onTap: () => Navigator.pop(context),
        ),
        CustomButton(
          text: widget.action,
          style: CustomButtonStyle.primary,
          onTap: _name.text.trim().isEmpty ? null : _submit,
        ),
      ],
    );
  }
}
