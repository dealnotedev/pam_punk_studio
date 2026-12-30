import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/clip_tag_chip.dart';
import '../app/ui/punk_toggle.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import '../catalog/project_summary.dart';
import 'clip_rating_badge.dart';
import 'gallery_section_header.dart';

const double _missingClipCoverHeight = 64;
const double _missingClipCoverWidth = _missingClipCoverHeight * 62 / 48;

Color _missingClipAccent(ThemeData theme) =>
    theme.dark ? const Color(0xFFF1CB83) : const Color(0xFF87541A);

class MissingClipsSection extends StatefulWidget {
  const MissingClipsSection({
    super.key,
    required this.clips,
    required this.projects,
    required this.onLocate,
    required this.onSearch,
    required this.onRemove,
    this.onSearchSelected,
    this.onRemoveSelected,
    this.enabled = true,
    this.cachedCover,
    this.busyClipKey,
  });

  final List<CatalogClip> clips;
  final Map<ClipFileKey, ProjectSummary> projects;
  final ValueChanged<CatalogClip>? onLocate;

  /// Returns false when the picker or search was cancelled.
  final Future<bool> Function(CatalogClip)? onSearch;
  final ValueChanged<CatalogClip>? onRemove;
  final ValueChanged<List<CatalogClip>>? onSearchSelected;
  final ValueChanged<List<CatalogClip>>? onRemoveSelected;
  final bool enabled;
  final Future<File?>? Function(CatalogClip)? cachedCover;
  final ClipFileKey? busyClipKey;

  @override
  State<MissingClipsSection> createState() => _MissingClipsSectionState();
}

class _MissingClipsSectionState extends State<MissingClipsSection> {
  bool _expanded = true;
  final _selected = <ClipFileKey>{};
  final _focus = FocusNode(debugLabel: 'Missing clips', skipTraversal: true);

  bool get _selectable =>
      widget.onSearchSelected != null || widget.onRemoveSelected != null;

  @override
  void didUpdateWidget(MissingClipsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_selectable) {
      _selected.clear();
    } else if (_selected.isNotEmpty && widget.clips != oldWidget.clips) {
      _selected.retainAll(widget.clips.map((clip) => clip.key));
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _changeSelection(VoidCallback change) {
    // Pointer activation need not focus the tapped control on desktop.
    if (!_focus.hasFocus) _focus.requestFocus();
    setState(change);
  }

  void _selectAll() => _changeSelection(
    () => _selected.addAll(widget.clips.map((clip) => clip.key)),
  );

  void _clearSelection() => _changeSelection(_selected.clear);

  List<CatalogClip> _selection() => [
    for (final clip in widget.clips)
      if (_selected.contains(clip.key)) clip,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final clips = widget.clips;
    if (clips.isEmpty) return const SliverToBoxAdapter();

    final enabled = widget.enabled && widget.busyClipKey == null;
    final onLocate = enabled ? widget.onLocate : null;
    final onSearch = enabled ? widget.onSearch : null;
    final onRemove = enabled ? widget.onRemove : null;
    final searchSelected = widget.onSearchSelected;
    final removeSelected = widget.onRemoveSelected;
    final canApply = enabled && _selected.isNotEmpty;
    final section = SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: LayoutBuilder(
            builder: (context, constraints) => GallerySectionHeader.collapsible(
              expanded: _expanded,
              onToggle: () => setState(() => _expanded = !_expanded),
              foregroundColor: _missingClipAccent(theme),
              title: Text(l10n.highlightsMissingClips),
              subtitle: Semantics(
                liveRegion: true,
                child: Text(
                  _selected.isEmpty
                      ? l10n.highlightsFolderVideoCount(clips.length)
                      : l10n.missingSelectedCount(
                          _selected.length,
                          clips.length,
                        ),
                ),
              ),
              trailing: _expanded && _selectable
                  ? _MissingClipToolbar(
                      width: constraints.maxWidth,
                      allSelected: _selected.length == clips.length,
                      mixed:
                          _selected.isNotEmpty &&
                          _selected.length < clips.length,
                      onChanged: enabled
                          ? (select) =>
                                select ? _selectAll() : _clearSelection()
                          : null,
                      onSearch: canApply && searchSelected != null
                          ? () => searchSelected(_selection())
                          : null,
                      onRemove: canApply && removeSelected != null
                          ? () => removeSelected(_selection())
                          : null,
                    )
                  : null,
            ),
          ),
        ),
        if (_expanded)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              14,
              GallerySectionHeader.gridTop,
              14,
              8,
            ),
            sliver: SliverList.separated(
              itemCount: clips.length,
              addSemanticIndexes: false,
              findItemIndexCallback: (key) {
                if (key is! ValueKey<ClipFileKey>) return null;
                final index = clips.indexWhere((clip) => clip.key == key.value);
                return index < 0 ? null : index;
              },
              separatorBuilder: (_, _) => const Gap(6),
              itemBuilder: (context, index) {
                final clip = clips[index];
                return _MissingClipCard(
                  key: ValueKey(clip.key),
                  clip: clip,
                  layerCount: widget.projects[clip.key]?.layerCount,
                  cover: widget.cachedCover?.call(clip),
                  busy: clip.key == widget.busyClipKey,
                  selected: _selectable ? _selected.contains(clip.key) : null,
                  onSelect: enabled && _selectable
                      ? (value) => _changeSelection(() {
                          if (value) {
                            _selected.add(clip.key);
                          } else {
                            _selected.remove(clip.key);
                          }
                        })
                      : null,
                  onLocate: onLocate == null ? null : () => onLocate(clip),
                  onSearch: onSearch == null
                      ? null
                      : () async {
                          final searched = await onSearch(clip);
                          if (searched &&
                              mounted &&
                              _selectable &&
                              widget.clips.any(
                                (item) => item.key == clip.key,
                              )) {
                            _changeSelection(() => _selected.add(clip.key));
                          }
                        },
                  onRemove: onRemove == null ? null : () => onRemove(clip),
                );
              },
            ),
          ),
      ],
    );
    if (!_selectable) return section;
    return Focus(
      focusNode: _focus,
      includeSemantics: false,
      onKeyEvent: (_, event) {
        const selectAll = SingleActivator(
          LogicalKeyboardKey.keyA,
          control: true,
        );
        const clear = SingleActivator(LogicalKeyboardKey.escape);
        if (_expanded &&
            enabled &&
            selectAll.accepts(event, HardwareKeyboard.instance)) {
          _selectAll();
          return KeyEventResult.handled;
        }
        if (canApply && clear.accepts(event, HardwareKeyboard.instance)) {
          _clearSelection();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: section,
    );
  }
}

/// Keep the same controls in one row regardless of selection. Only the
/// available width and text scale change which buttons need compact icons.
class _MissingClipToolbar extends StatelessWidget {
  const _MissingClipToolbar({
    required this.width,
    required this.allSelected,
    required this.mixed,
    required this.onChanged,
    required this.onSearch,
    required this.onRemove,
  });

  final double width;
  final bool allSelected;
  final bool mixed;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onSearch;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final hasSelection = allSelected || mixed;
    final selectLabel = hasSelection ? l10n.funSelectNone : l10n.funSelectAll;
    final tight = width < 330;
    final spacing = tight ? 2.0 : 6.0;
    final padding = tight ? 4.0 : 8.0;
    const buttonPadding = EdgeInsets.symmetric(vertical: 7, horizontal: 8);
    final labelStyle = DefaultTextStyle.of(context).style.copyWith(
      fontSize: CustomButton.labelSize,
      fontWeight: FontWeight.w600,
    );
    double textWidth(String text) => TextPainter.computeWidth(
      text: TextSpan(text: text, style: labelStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    ).ceilToDouble();

    // Leave space for the heading, the group checkbox and the gaps.
    final available = width - 208 - 24 - 3 * spacing;
    final buttonWidths =
        textWidth(l10n.highlightsFindMissingClipInFolder) +
        textWidth(l10n.highlightsDeleteClipDataAction) +
        2 * (buttonPadding.horizontal + 16 + 8);
    final labels = buttonWidths <= available;

    Widget action({
      required String label,
      required PunkGlyph icon,
      required VoidCallback? onTap,
      required String tooltip,
    }) {
      if (labels) {
        return CustomButton(
          style: CustomButtonStyle.secondary,
          padding: buttonPadding,
          prefixIcon: icon,
          text: label,
          tooltip: tooltip,
          onTap: onTap,
        );
      }
      return RippleIcon(
        size: 16,
        padding: padding,
        borderRadius: BorderRadius.circular(6),
        tooltip: tooltip,
        disabledReason: !hasSelection ? l10n.missingSelectHint : null,
        background: theme.surfaceSecondary,
        iconWidget: PunkIcon(
          icon,
          size: 16,
          color: icon == PunkGlyph.delete
              ? theme.colorScheme.error
              : theme.accentColor,
        ),
        onTap: onTap,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: selectLabel,
          excludeFromSemantics: true,
          child: PunkCheckbox.iconOnly(
            label: selectLabel,
            value: allSelected,
            mixed: mixed,
            onChanged: onChanged,
          ),
        ),
        Gap(2 * spacing),
        action(
          label: l10n.highlightsFindMissingClipInFolder,
          tooltip: l10n.missingFindSelected,
          icon: PunkGlyph.folderOpen,
          onTap: onSearch,
        ),
        Gap(spacing),
        action(
          label: l10n.highlightsDeleteClipDataAction,
          tooltip: l10n.missingDeleteSelected,
          icon: PunkGlyph.delete,
          onTap: onRemove,
        ),
      ],
    );
  }
}

class _MissingClipCard extends StatelessWidget {
  const _MissingClipCard({
    super.key,
    required this.clip,
    required this.layerCount,
    required this.cover,
    required this.busy,
    required this.selected,
    required this.onSelect,
    required this.onLocate,
    required this.onSearch,
    required this.onRemove,
  });

  final CatalogClip clip;
  final int? layerCount;
  final Future<File?>? cover;
  final bool busy;
  final bool? selected;
  final ValueChanged<bool>? onSelect;
  final VoidCallback? onLocate;
  final VoidCallback? onSearch;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final file = File(clip.path);
    final name = file.uri.pathSegments.last;
    final annotated = clip.rating != null || clip.tags.isNotEmpty;
    final details = Row(
      children: [
        if (selected case final checked?) ...[
          PunkCheckbox.iconOnly(
            label: l10n.missingSelectClip(name),
            value: checked,
            onChanged: onSelect,
          ),
          const Gap(8),
        ],
        if (cover == null)
          const _MissingClipCover()
        else
          FutureBuilder<File?>(
            future: cover,
            builder: (context, snapshot) {
              final thumbnail = snapshot.data;
              if (thumbnail == null) return const _MissingClipCover();
              return ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.file(
                  thumbnail,
                  width: _missingClipCoverWidth,
                  height: _missingClipCoverHeight,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const _MissingClipCover(),
                ),
              );
            },
          ),
        const Gap(10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.textColorPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              _OriginalFolderLink(path: file.parent.path),
              if (annotated || layerCount != null) ...[
                const Gap(6),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (layerCount case final count?)
                      Text(
                        l10n.editLayerCount(count),
                        style: TextStyle(
                          color: theme.textColorSecondary,
                          fontSize: 12,
                        ),
                      ),
                    if (clip.rating case final rating?)
                      ClipRatingBadge(rating: rating),
                    for (final tag in clip.tags) ClipTagChip(label: tag),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (busy)
          SizedBox.square(
            dimension: 15,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: theme.accentColor,
              semanticsLabel: l10n.highlightsMissingClipUpdating,
            ),
          ),
        _MissingClipSearchActions(onLocate: onLocate, onSearch: onSearch),
        Semantics(
          label: l10n.highlightsRemoveMissingClip,
          child: RippleIcon(
            size: 16,
            padding: 8,
            borderRadius: BorderRadius.circular(6),
            tooltip: l10n.highlightsRemoveMissingClipTooltip,
            hoverColor: theme.colorScheme.error.withValues(alpha: 0.10),
            iconWidget: PunkIcon(
              PunkGlyph.close,
              size: 16,
              color: theme.textColorSecondary,
            ),
            onTap: onRemove,
          ),
        ),
      ],
    );
    return Semantics(
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected == true
              ? Color.lerp(theme.galleryCardSurface, theme.accentColor, .06)
              : theme.galleryCardSurface,
          border: Border.all(
            color: selected == true ? theme.accentColor : theme.border,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final inline =
                  constraints.maxWidth >= 600 &&
                  MediaQuery.textScalerOf(context).scale(12) <= 15;
              if (inline) {
                return Row(
                  children: [
                    Expanded(child: details),
                    const Gap(14),
                    actions,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [details, const Gap(6), actions],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _MissingClipSearchActions extends StatelessWidget {
  const _MissingClipSearchActions({
    required this.onLocate,
    required this.onSearch,
  });

  final VoidCallback? onLocate;
  final VoidCallback? onSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    Widget segment({
      required String label,
      required String tooltip,
      required PunkGlyph icon,
      required VoidCallback? onTap,
    }) {
      final foreground = onTap == null
          ? theme.textColorDisabled
          : theme.textColorPrimary;
      return Semantics(
        button: true,
        enabled: onTap != null,
        child: Tooltip(
          message: tooltip,
          child: InkWell(
            onTap: onTap,
            hoverColor: theme.accentColor.withValues(alpha: 0.12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  PunkIcon(icon, size: 16, color: foreground),
                  const Gap(6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      color: theme.inputBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(7),
        side: BorderSide(color: theme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicWidth(
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: segment(
                  label: l10n.highlightsLocateMissingClip,
                  tooltip: l10n.highlightsLocateMissingClipTooltip,
                  icon: PunkGlyph.openVideo,
                  onTap: onLocate,
                ),
              ),
              VerticalDivider(width: 1, thickness: 1, color: theme.border),
              Expanded(
                child: segment(
                  label: l10n.highlightsFindMissingClipInFolder,
                  tooltip: l10n.highlightsFindMissingClipInFolderTooltip,
                  icon: PunkGlyph.folderOpen,
                  onTap: onSearch,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OriginalFolderLink extends StatelessWidget {
  const _OriginalFolderLink({required this.path});

  final String path;

  Future<void> _copyPath(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: path));
      message = l10n.highlightsMissingFolderPathCopied;
    } on PlatformException {
      message = l10n.highlightsMissingFolderPathCopyError;
    }
    if (messenger.mounted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    void copy() => unawaited(_copyPath(context));

    return Semantics(
      button: true,
      label: context.l10n.highlightsCopyMissingFolderPath(path),
      onTap: copy,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: copy,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.accentColor,
                      decoration: TextDecoration.underline,
                      decorationColor: theme.accentColor.withValues(
                        alpha: 0.55,
                      ),
                      fontSize: 12,
                    ),
                  ),
                ),
                const Gap(5),
                PunkIcon(PunkGlyph.copy, size: 14, color: theme.accentColor),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MissingClipCover extends StatelessWidget {
  const _MissingClipCover();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final warning = _missingClipAccent(theme);
    return SizedBox(
      width: _missingClipCoverWidth,
      height: _missingClipCoverHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [theme.galleryCoverSurface, theme.surfaceSecondary],
          ),
          border: Border.all(color: theme.border),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            PunkIcon(
              PunkGlyph.movie,
              size: 25,
              color: theme.textColorSecondary,
            ),
            PositionedDirectional(
              end: 3,
              bottom: 3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color.lerp(theme.inputBackground, warning, 0.14),
                  border: Border.all(color: warning.withValues(alpha: 0.48)),
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: PunkIcon(PunkGlyph.warning, size: 12, color: warning),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
