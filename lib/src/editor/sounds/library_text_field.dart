import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/ui/punk_text_field.dart';

/// Drawer fields keep spaces for typing instead of triggering editor playback.
/// Esc clears a filled field before it reaches the editor.
class LibraryTextField extends StatelessWidget {
  const LibraryTextField({
    super.key,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.maxCharacters,
    this.focusNode,
  });

  final String label;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final int? maxCharacters;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) {
      if (event.logicalKey == LogicalKeyboardKey.space) {
        return KeyEventResult.skipRemainingHandlers;
      }
      if (event.logicalKey == LogicalKeyboardKey.escape &&
          event is KeyDownEvent &&
          controller.text.isNotEmpty) {
        controller.clear();
        onChanged('');
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: PunkTextField(
      label: label,
      controller: controller,
      onChanged: onChanged,
      maxCharacters: maxCharacters,
      focusNode: focusNode,
    ),
  );
}
