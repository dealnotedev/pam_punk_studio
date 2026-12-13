import 'package:material_ui/material_ui.dart';

import 'punk_input_border.dart';
import 'themes.dart';

/// A labeled input with an optional soft limit measured in UTF-16 code units.
/// Keep the full draft editable when it exceeds a service's limit.
class PunkTextField extends StatefulWidget {
  const PunkTextField({
    super.key,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.hintText,
    this.limit,
    this.minLines = 1,
    this.maxLines = 1,
  });

  final String label;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String? hintText;
  final int? limit;
  final int minLines;
  final int maxLines;

  @override
  State<PunkTextField> createState() => _PunkTextFieldState();
}

class _PunkTextFieldState extends State<PunkTextField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_focus, widget.controller]),
      builder: (context, _) {
        final length = widget.controller.text.length;
        final limit = widget.limit;
        final over = limit != null && length > limit;
        final error = theme.colorScheme.error;
        final invalidBorder = over
            ? PunkInputBorder(borderSide: BorderSide(color: error, width: 1.5))
            : null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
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
            const SizedBox(height: 8),
            Semantics(
              label: widget.label,
              child: TextField(
                focusNode: _focus,
                controller: widget.controller,
                minLines: widget.minLines,
                maxLines: widget.maxLines,
                onChanged: widget.onChanged,
                style: theme.textTheme.bodyMedium,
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
