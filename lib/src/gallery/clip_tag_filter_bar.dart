import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/clip_tag_chip.dart';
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
    required this.onRemove,
    required this.onClear,
  });

  final List<String> tags;
  final bool untagged;
  final int clipCount;
  final bool matchAll;
  final VoidCallback? onSearch;
  final ValueChanged<bool>? onMatchAllChanged;
  final ValueChanged<String>? onRemove;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final single = untagged ? l10n.clipTagUntagged : tags.singleOrNull;
    final matching = single != null
        ? null
        : GalleryToggle<bool>(
            label: l10n.clipTagSearch,
            value: matchAll,
            onChanged: onMatchAllChanged,
            options: [
              GalleryToggleOption(true, l10n.clipTagMatchAll),
              GalleryToggleOption(false, l10n.clipTagMatchAny),
            ],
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
          final clear = Semantics(
            label: switch (single) {
              _ when !compact => null,
              null => l10n.clipTagClearAll,
              _ => l10n.clipTagRemoveFilter(single),
            },
            child: CustomButton(
              style: CustomButtonStyle.secondary,
              prefixIcon: PunkGlyph.close,
              text: compact ? '' : l10n.clipTagClearAll,
              padding: compact ? const EdgeInsets.all(7) : null,
              onTap: onClear,
            ),
          );
          return GallerySectionHeader(
            icon: untagged ? PunkGlyph.untagged : PunkGlyph.tag,
            iconLabel: l10n.clipTagSearch,
            onIconTap: onSearch,
            title: single == null ? _tagChips(context) : Text(single),
            subtitle: Semantics(
              liveRegion: true,
              child: Text(l10n.clipTagFilterCount(clipCount)),
            ),
            trailing: matching != null && inline
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [matching, clear],
                  )
                : clear,
            below: inline ? null : matching,
          );
        },
      ),
    );
  }

  Widget _tagChips(BuildContext context) {
    final scroll = ScrollConfiguration.of(context);
    final remove = onRemove;
    return ScrollConfiguration(
      behavior: scroll.copyWith(
        dragDevices: {...scroll.dragDevices, PointerDeviceKind.mouse},
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              for (final tag in tags)
                ConstrainedBox(
                  key: ValueKey(tag),
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth.clamp(0, 190),
                  ),
                  child: ClipTagChip.removable(
                    label: tag,
                    removeLabel: context.l10n.clipTagRemoveFilter(tag),
                    onRemove: remove == null ? null : () => remove(tag),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
