import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/themes.dart';
import '../catalog/clip_tags.dart';

Future<void> showClipTagsDialog(
  BuildContext context, {
  required List<String> tags,
  required Future<void> Function(List<String>) onSave,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) => _ClipTagsDialog(tags: tags, onSave: onSave),
);

class _ClipTagsDialog extends StatefulWidget {
  const _ClipTagsDialog({required this.tags, required this.onSave});

  final List<String> tags;
  final Future<void> Function(List<String>) onSave;

  @override
  State<_ClipTagsDialog> createState() => _ClipTagsDialogState();
}

class _ClipTagsDialogState extends State<_ClipTagsDialog> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  late var _tags = normalizeClipTags(widget.tags);
  bool _saving = false;
  bool _saveFailed = false;

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _addTag() {
    if (_saving || _input.text.trim().isEmpty) return;
    setState(() => _tags = normalizeClipTags([..._tags, _input.text]));
    _input.clear();
    _inputFocus.requestFocus();
  }

  void _removeTag(String tag) {
    if (_saving) return;
    setState(
      () => _tags = [
        for (final current in _tags)
          if (current != tag) current,
      ],
    );
  }

  void _cancel() {
    if (!_saving) Navigator.of(context).pop();
  }

  Future<void> _save() async {
    if (_saving) return;
    final tags = normalizeClipTags([..._tags, _input.text]);
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      await widget.onSave(tags);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return PopScope(
      canPop: !_saving,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
        child: AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.all(16),
          backgroundColor: theme.surfaceSecondary,
          surfaceTintColor: Colors.transparent,
          shape: BeveledRectangleBorder(
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(12),
              bottomLeft: Radius.circular(12),
            ),
            side: BorderSide(color: theme.border),
          ),
          title: Text(l10n.clipTagsEdit),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_tags.isNotEmpty) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in _tags)
                        InputChip(
                          key: ValueKey(tag),
                          label: Text(
                            tag,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          labelStyle: TextStyle(color: theme.textColorPrimary),
                          backgroundColor: theme.accentSubtle,
                          isEnabled: !_saving,
                          deleteIcon: PunkIcon(
                            PunkGlyph.close,
                            size: 12,
                            color: theme.textColorSecondary,
                          ),
                          deleteButtonTooltipMessage: l10n.clipTagsRemove(tag),
                          onDeleted: () => _removeTag(tag),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        focusNode: _inputFocus,
                        autofocus: true,
                        enabled: !_saving,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _addTag(),
                        decoration: InputDecoration(
                          labelText: l10n.clipTagsEntryLabel,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ValueListenableBuilder(
                      valueListenable: _input,
                      builder: (context, input, _) => CustomButton(
                        text: l10n.clipTagsAddTag,
                        style: CustomButtonStyle.secondary,
                        onTap: !_saving && input.text.trim().isNotEmpty
                            ? _addTag
                            : null,
                      ),
                    ),
                  ],
                ),
                if (_saveFailed) ...[
                  const SizedBox(height: 10),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      l10n.clipTagsSaveFailed,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _saving ? null : _cancel,
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            CustomButton(
              text: l10n.clipTagsSave,
              style: CustomButtonStyle.primary,
              loading: _saving,
              onTap: _saving ? null : _save,
            ),
          ],
        ),
      ),
    );
  }
}
