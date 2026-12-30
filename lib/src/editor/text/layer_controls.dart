import 'package:material_ui/material_ui.dart';

import '../../app/ui/themes.dart';

/// A library action with an optional, independently clipped preview. The
/// surrounding surface stays visible when a preview paints edge to edge.
class LayerTile extends StatelessWidget {
  const LayerTile({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.preview,
    this.hint,
    this.onHover,
    this.onFocusChange,
  });

  final String label;
  final String? hint;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onHover;
  final ValueChanged<bool>? onFocusChange;
  final Widget? preview;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    hint: hint,
    button: true,
    enabled: onTap != null,
    child: PunkAction(
      onTap: onTap,
      onHover: onHover,
      onFocusChange: onFocusChange,
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (preview case final artwork?)
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 5, 5, 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: artwork,
                ),
              ),
            child,
          ],
        ),
      ),
    ),
  );
}

/// A compact, mutually exclusive value in a timing inspector.
class LayerChoice extends StatelessWidget {
  const LayerChoice({
    super.key,
    required this.text,
    required this.selected,
    required this.onTap,
    this.label,
    this.compact = false,
  });

  final String text;
  final String? label;
  final bool selected;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = compact
        ? theme.textTheme.labelSmall
        : theme.textTheme.labelMedium;
    return Semantics(
      label: label,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      enabled: onTap != null,
      button: true,
      child: PunkAction(
        onTap: onTap,
        selected: selected,
        radius: 9,
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: style?.copyWith(
            color: onTap == null
                ? theme.textColorDisabled
                : selected
                ? theme.accentColor
                : theme.textColorPrimary,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
