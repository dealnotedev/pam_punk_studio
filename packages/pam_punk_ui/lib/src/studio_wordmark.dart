import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

import 'themes.dart';

class StudioWordmark extends StatelessWidget {
  const StudioWordmark({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: title,
      excludeSemantics: true,
      // Leave the title available to the window drag area underneath.
      child: IgnorePointer(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          textDirection: TextDirection.ltr,
          children: [
            Text(
              'PAM PUNK',
              maxLines: 1,
              style: TextStyle(
                color: theme.textColorPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                fontStyle: FontStyle.italic,
                height: 1,
              ),
            ),
            const Gap(7),
            Text(
              'STUDIO',
              maxLines: 1,
              style: TextStyle(
                color: theme.textColorSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                letterSpacing: 1.2,
                height: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
