import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/menu.dart';
import 'gallery_section_header.dart';
import 'gallery_toggle.dart';

class ClipTagFilterBar extends StatelessWidget {
  const ClipTagFilterBar({
    super.key,
    required this.tags,
    this.untagged = false,
    required this.clipCount,
    required this.matchAll,
    required this.onSearch,
    required this.onMatchAllChanged,
    required this.onClear,
  });

  final List<String> tags;
  final bool untagged;
  final int clipCount;
  final bool matchAll;
  final VoidCallback? onSearch;
  final ValueChanged<bool>? onMatchAllChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final multiple = tags.length > 1;
    final count = Semantics(
      liveRegion: true,
      child: Text(l10n.clipTagFilterCount(clipCount)),
    );
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textSize = MediaQuery.textScalerOf(context).scale(12);
          final compact = constraints.maxWidth < 420 || textSize > 15;
          final inline =
              constraints.maxWidth >= 640 &&
              constraints.maxWidth >= 56 * textSize;
          final matching = multiple && !compact
              ? GalleryToggle<bool>(
                  label: l10n.clipTagSearch,
                  value: matchAll,
                  onChanged: onMatchAllChanged,
                  options: [
                    GalleryToggleOption(true, l10n.clipTagMatchAll),
                    GalleryToggleOption(false, l10n.clipTagMatchAny),
                  ],
                )
              : null;
          return GallerySectionHeader(
            icon: untagged ? PunkGlyph.untagged : PunkGlyph.tag,
            iconLabel: l10n.clipTagSearch,
            onIconTap: onSearch,
            title: InkWell(
              onTap: onSearch,
              borderRadius: BorderRadius.circular(4),
              child: multiple
                  ? _TagNames(tags: tags, compact: compact)
                  : Text(untagged ? l10n.clipTagUntagged : tags.single),
            ),
            subtitle: compact && multiple
                ? _compactSubtitle(context, count)
                : count,
            trailing: compact
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      if (inline && matching != null) matching,
                      CustomButton(
                        style: CustomButtonStyle.secondary,
                        prefixIcon: PunkGlyph.close,
                        text: l10n.clipTagClearAll,
                        onTap: onClear,
                      ),
                    ],
                  ),
            below: inline ? null : matching,
          );
        },
      ),
    );
  }

  Widget _compactSubtitle(BuildContext context, Widget count) {
    final l10n = context.l10n;
    final menu = ListenerMenu<bool>.inline(
      label: matchAll ? l10n.clipTagMatchAll : l10n.clipTagMatchAny,
      onSelected: onMatchAllChanged,
      items: [
        ListenerMenuItem(
          value: true,
          label: l10n.clipTagMatchAll,
          checked: matchAll,
        ),
        ListenerMenuItem(
          value: false,
          label: l10n.clipTagMatchAny,
          checked: !matchAll,
        ),
      ],
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        count,
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            const ExcludeSemantics(child: Text('·')),
            Flexible(child: menu),
          ],
        ),
      ],
    );
  }
}

class _TagNames extends StatelessWidget {
  const _TagNames({required this.tags, required this.compact});

  final List<String> tags;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final names = tags.join(', ');
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!compact || tags.length == 2) {
          final painter = TextPainter(
            text: TextSpan(
              text: names,
              style: DefaultTextStyle.of(context).style,
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
            ellipsis: '…',
          )..layout(maxWidth: constraints.maxWidth);
          final fits = !painter.didExceedMaxLines;
          painter.dispose();
          if (fits) return Text(names);
        }
        // Reserve the count even if the first tag itself has to be shortened.
        return Semantics(
          label: names,
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(tags.first)),
              Text(' +${tags.length - 1}'),
            ],
          ),
        );
      },
    );
  }
}
