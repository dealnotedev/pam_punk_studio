import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/clip_tag_chip.dart';
import '../app/ui/themes.dart';

class ClipTagBar extends StatelessWidget {
  const ClipTagBar({super.key, required this.tags, required this.onEdit});

  final List<String> tags;
  final VoidCallback? onEdit;

  static const _gap = Gap(6);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (tags.isNotEmpty) ...[
          Flexible(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: {
                  ...ScrollConfiguration.of(context).dragDevices,
                  PointerDeviceKind.mouse,
                },
              ),
              child: PunkScrollView(
                showScrollbar: false,
                fadeExtent: 12,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, tag) in tags.indexed) ...[
                        if (index > 0) _gap,
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 190),
                          child: ClipTagChip(label: tag),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          _gap,
        ],
        Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          child: ClipTagChip.action(
            label: tags.isEmpty ? l10n.clipTagsAdd : l10n.clipTagsEdit,
            onTap: onEdit,
          ),
        ),
      ],
    );
  }
}
