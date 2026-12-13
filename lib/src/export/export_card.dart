import 'package:material_ui/material_ui.dart';

import '../app/ui/themes.dart';

class ExportCard extends StatelessWidget {
  const ExportCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: Theme.of(context).cardDecoration,
    child: Material(
      type: MaterialType.transparency,
      child: Padding(padding: const EdgeInsets.all(12), child: child),
    ),
  );
}
