import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

import 'punk_input_border.dart';
import 'themes.dart';

/// A labeled field with an optional live counter. [limit] is a soft UTF-16
/// limit for service drafts. [maxCharacters] enforces a grapheme limit.
class PunkTextField extends StatefulWidget {
  const PunkTextField({
    super.key,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.labelAction,
    this.focusNode,
    this.fontFamilyFallback,
    this.hintText,
    this.limit,
    this.maxCharacters,
    this.minLines = 1,
    this.maxLines = 1,
  }) : assert(limit == null || maxCharacters == null);

  final String label;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final Widget? labelAction;
  final FocusNode? focusNode;
  final List<String>? fontFamilyFallback;
  final String? hintText;
  final int? limit;
  final int? maxCharacters;
  final int minLines;
  final int maxLines;

  @override
  State<PunkTextField> createState() => _PunkTextFieldState();
}

class _PunkTextFieldState extends State<PunkTextField> {
  FocusNode? _internalFocus;
  FocusNode get _focus => widget.focusNode ?? (_internalFocus ??= FocusNode());

  @override
  void dispose() {
    _internalFocus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_focus, widget.controller]),
      builder: (context, _) {
        final text = widget.controller.text;
        final length = widget.maxCharacters == null
            ? text.length
            : text.characters.length;
        final limit = widget.limit ?? widget.maxCharacters;
        final over = limit != null && length > limit;
        final error = theme.colorScheme.error;
        final invalidBorder = over
            ? PunkInputBorder(
                lighting: PunkLighting.of(theme.brightness),
                borderSide: BorderSide(color: error, width: 1.5),
              )
            : null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    children: [
                      ExcludeSemantics(
                        child: Text(
                          widget.label,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: over
                                ? error
                                : _focus.hasFocus
                                ? theme.accentColor
                                : theme.textColorPrimary,
                          ),
                        ),
                      ),
                      if (limit != null)
                        Text(
                          '$length / $limit',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: over ? error : theme.textColorSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ),
                ?widget.labelAction,
              ],
            ),
            const Gap(8),
            Semantics(
              label: widget.label,
              child: TextField(
                focusNode: _focus,
                controller: widget.controller,
                minLines: widget.minLines,
                maxLines: widget.maxLines,
                inputFormatters: [
                  if (widget.maxCharacters case final max?)
                    LengthLimitingTextInputFormatter(
                      max,
                      maxLengthEnforcement: MaxLengthEnforcement.enforced,
                    ),
                ],
                onChanged: widget.onChanged,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFamilyFallback: widget.fontFamilyFallback,
                ),
                decoration: InputDecoration(
                  hintText: widget.hintText,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  enabledBorder: invalidBorder,
                  focusedBorder: invalidBorder,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
