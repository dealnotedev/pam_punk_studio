import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/menu.dart';
import '../app/ui/punk_dialog.dart';
import '../app/ui/punk_text_field.dart';
import '../app/ui/ripple_icon.dart';
import 'text/caption.dart';
import 'text/caption_controller.dart';
import 'text/layer_label.dart';

enum _Action { inspect, rename, duplicate, savePreset, leave, ungroup, remove }

Future<void> confirmGroupRemoval(
  BuildContext context,
  CaptionController controller,
) async {
  final group = controller.selectedGroup;
  if (!controller.ready || group.isEmpty) return;
  final layers = controller.layers;
  final selected = controller.selected;
  final l10n = context.l10n;
  final confirmed = await confirmPunkAction(
    context,
    title: l10n.groupRemoveTitle,
    item: PunkDialogItem(icon: PunkGlyph.layers, label: group.first.groupName!),
    message: l10n.groupRemoveInfo(group.length),
    action: l10n.groupRemoveAll,
    destructive: true,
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
    this.onSavePreset,
  });

  final CaptionController controller;
  final Set<int> checked;
  final VoidCallback onClear;
  final VoidCallback onInspectGroup;
  final bool compact;

  /// Opens the preset editor with the checked layers or the group.
  final VoidCallback? onSavePreset;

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
    final initial = member?.groupName ?? _defaultName(context.l10n.layerGroup);
    final splits = member == null ? controller.groupingSplits(ids) : 0;
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _NameDialog(
        initial: initial,
        rename: member != null,
        warning: splits > 0
            ? context.l10n.layerGroupSplitWarning(splits)
            : null,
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
      child: checked.isEmpty
          ? _menu(context, member!)
          : _selection(context, member?.groupId == null ? null : member),
    );
  }

  Widget _selection(BuildContext context, Caption? member) {
    final l10n = context.l10n;
    if (member != null) return _addition(context, member);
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
        if (onSavePreset case final save?)
          RippleIcon(
            iconWidget: const PunkIcon(PunkGlyph.savedPreset, size: 16),
            size: 16,
            padding: compact ? 4 : 8,
            tooltip: l10n.layerGroupSavePreset,
            onTap: save,
          ),
        RippleIcon(
          iconWidget: const PunkIcon(PunkGlyph.close, size: 16),
          size: 16,
          padding: compact && onSavePreset != null ? 4 : 8,
          tooltip: l10n.funSelectNone,
          onTap: onClear,
        ),
      ],
    );
  }

  /// With a group selected, the checked layers join it instead.
  Widget _addition(BuildContext context, Caption member) {
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Flexible(
          child: CustomButton(
            text: compact
                ? '${checked.length}'
                : '${l10n.layerGroupAdd} (${checked.length})',
            style: CustomButtonStyle.secondary,
            prefixIcon: PunkGlyph.add,
            tooltip: l10n.layerGroupAddTo(member.groupName!),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            onTap: () => _join(context, member),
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

  /// Adding a layer that shows in every play of a replay splits it. Ask
  /// first, because each play then changes on its own.
  Future<void> _join(BuildContext context, Caption member) async {
    final ids = checked.toSet();
    final group = member.groupId!;
    final layers = controller.layers;
    final splits = controller.groupingSplits(ids, group: group);
    if (splits > 0) {
      final l10n = context.l10n;
      final confirmed = await confirmPunkAction(
        context,
        title: l10n.layerGroupAddTo(member.groupName!),
        message: l10n.layerGroupSplitWarning(splits),
        action: l10n.layerGroupAdd,
      );
      if (!confirmed ||
          !context.mounted ||
          !identical(layers, controller.layers)) {
        return;
      }
    }
    if (controller.addToGroup(ids, group)) onClear();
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
          value: _Action.duplicate,
          label: l10n.layerGroupDuplicate,
          icon: PunkGlyph.duplicate,
          disabledReason: controller.canDuplicateGroup
              ? null
              : l10n.captionDuplicateNoRoom,
        ),
        if (onSavePreset != null)
          PunkMenuItem(
            value: _Action.savePreset,
            label: l10n.layerGroupSavePreset,
            icon: PunkGlyph.savedPreset,
          ),
        // Only a selected member can leave. A selected group acts as a whole.
        if (!controller.groupSelected)
          PunkMenuItem(
            value: _Action.leave,
            label: l10n.layerGroupLeave(layerName(context, member)),
            icon: PunkGlyph.close,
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
          case _Action.duplicate:
            controller.duplicateGroup();
          case _Action.savePreset:
            onSavePreset?.call();
          case _Action.leave:
            if (controller.selected?.id == member.id) {
              controller.removeFromGroup(member.id);
            }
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
  const _NameDialog({
    required this.initial,
    required this.rename,
    this.warning,
  });

  final String initial;
  final bool rename;

  /// Says how grouping changes the layers, shown below the name.
  final String? warning;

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
    final l10n = context.l10n;
    return PunkDialog(
      title: widget.rename ? l10n.layerGroupRename : l10n.layerGroupCreate,
      actions: [
        CustomButton(
          text: MaterialLocalizations.of(context).cancelButtonLabel,
          style: CustomButtonStyle.outlined,
          onTap: () => Navigator.pop(context),
        ),
        CustomButton(
          text: widget.rename
              ? l10n.layerGroupRenameAction
              : l10n.layerGroupCreateAction,
          style: CustomButtonStyle.primary,
          onTap: _name.text.trim().isEmpty ? null : _submit,
        ),
      ],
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PunkTextField(
              label: l10n.layerGroupName,
              controller: _name,
              focusNode: _focus,
              maxCharacters: Caption.maxLength,
              onChanged: (_) => setState(() {}),
            ),
            if (widget.warning case final warning?) ...[
              const Gap(12),
              Text(warning, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}
