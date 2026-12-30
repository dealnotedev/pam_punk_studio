import 'package:material_ui/material_ui.dart';

import '../app/ui/themes.dart';

/// Tall drawers move the edited duration from the source to the output table.
/// Keeping both sections in one scope preserves focus and scroll on resize.
class ExportDrawerLayout extends InheritedWidget {
  const ExportDrawerLayout({
    super.key,
    required this.detailedDuration,
    required super.child,
  });

  final Duration? detailedDuration;

  static Duration? detailedDurationOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ExportDrawerLayout>()
      ?.detailedDuration;

  @override
  bool updateShouldNotify(ExportDrawerLayout oldWidget) =>
      oldWidget.detailedDuration != detailedDuration;
}

class ExportHeading extends StatelessWidget {
  const ExportHeading(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Text(
        label,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: theme.textColorPrimary,
        ),
      ),
    );
  }
}

class ExportDetailRow extends StatelessWidget {
  const ExportDetailRow(this.label, this.value, {super.key, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Text(
            label,
            style: TextStyle(color: theme.textColorSecondary, fontSize: 13),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 13,
                color: color ?? theme.textColorPrimary,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Groups related controls. Use [PunkDepth.flat] inside a raised drawer.
class ExportCard extends StatelessWidget {
  const ExportCard({
    super.key,
    required this.child,
    this.depth = PunkDepth.panel,
    this.padding = const EdgeInsets.all(12),
  });

  const ExportCard.flat({super.key, required this.child})
    : depth = PunkDepth.flat,
      padding = EdgeInsets.zero;

  final Widget child;
  final PunkDepth depth;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => PunkSurface(
    depth: depth,
    radius: 18,
    padding: padding,
    child: Material(type: MaterialType.transparency, child: child),
  );
}
