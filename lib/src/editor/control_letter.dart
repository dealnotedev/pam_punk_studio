import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Preserve remapped Latin shortcuts and use the physical key for other scripts.
class ControlLetter extends ShortcutActivator {
  const ControlLetter(this.logical, this.physical);

  final LogicalKeyboardKey logical;
  final PhysicalKeyboardKey physical;

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) {
    if (event is! KeyDownEvent ||
        !state.isControlPressed ||
        state.isShiftPressed ||
        state.isAltPressed ||
        state.isMetaPressed) {
      return false;
    }
    final key = event.logicalKey;
    final latin =
        key.keyId >= LogicalKeyboardKey.keyA.keyId &&
        key.keyId <= LogicalKeyboardKey.keyZ.keyId;
    return latin ? key == logical : event.physicalKey == physical;
  }

  @override
  String debugDescribeKeys() => 'Ctrl+${logical.keyLabel}';
}
