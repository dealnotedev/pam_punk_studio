import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Give the nearest control its normal keyboard activation before treating
/// Space as a transport shortcut. Text input belongs to the platform IME.
class EditorShortcuts extends StatelessWidget {
  const EditorShortcuts({
    super.key,
    required this.bindings,
    required this.onPlayback,
    required this.child,
  });

  final Map<ShortcutActivator, VoidCallback> bindings;
  final VoidCallback onPlayback;
  final Widget child;

  KeyEventResult _space(FocusNode node, KeyEvent event) {
    if (!const SingleActivator(LogicalKeyboardKey.space)
        .accepts(event, HardwareKeyboard.instance)) {
      return KeyEventResult.ignored;
    }
    final focused = primaryFocus?.context;
    if (focused == null) return KeyEventResult.ignored;
    if (focused.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    const intent = ActivateIntent();
    final action = Actions.maybeFind<ActivateIntent>(focused);
    if (action != null) {
      if (action.isEnabled(intent)) Actions.invoke(focused, intent);
    } else {
      onPlayback();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: bindings,
    child: Focus(canRequestFocus: false, onKeyEvent: _space, child: child),
  );
}
