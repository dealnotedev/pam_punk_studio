import 'package:flutter/widgets.dart';

import '../../app/ui/punk_emoji_picker.dart';

// The Windows bitmap emoji font also contains a full-width space. Selecting it
// as a fallback for the entire caption changes word spacing and wrapping.
const _emojiPattern =
    r'[\p{Extended_Pictographic}\p{Regional_Indicator}\u20e3]';
final _symbol = RegExp(_emojiPattern, unicode: true);

TextSpan captionText(String text, TextStyle? style) {
  if (!_symbol.hasMatch(text)) return TextSpan(text: text, style: style);
  final runs = <TextSpan>[];
  var start = 0;
  var index = 0;
  for (final character in text.characters) {
    if (_symbol.hasMatch(character)) {
      if (index > start) runs.add(TextSpan(text: text.substring(start, index)));
      runs.add(
        TextSpan(
          text: character,
          style: const TextStyle(fontFamily: PunkEmojiPicker.fontFamily),
        ),
      );
      start = index + character.length;
    }
    index += character.length;
  }
  if (start < index) runs.add(TextSpan(text: text.substring(start)));
  return TextSpan(style: style, children: runs);
}

class CaptionTextController extends TextEditingController {
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (withComposing &&
        value.isComposingRangeValid &&
        !value.composing.isCollapsed) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: true,
      );
    }
    return captionText(text, style);
  }
}
