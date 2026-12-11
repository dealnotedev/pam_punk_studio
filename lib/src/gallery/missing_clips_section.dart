import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/clip_tag_chip.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../catalog/clip_rating_store.dart';
import 'clip_rating_badge.dart';

const double _missingClipCoverHeight = 64;
const double _missingClipCoverWidth = _missingClipCoverHeight * 62 / 48;

Color _missingClipAccent(ThemeData theme) =>
    theme.dark ? const Color(0xFFF1CB83) : const Color(0xFF87541A);

class MissingClipsSection extends StatefulWidget {
  const MissingClipsSection({
    super.key,
    required this.clips,
    required this.onLocate,
    required this.onSearch,
    required this.onRemove,
    required this.showActions,
    this.cachedCover,
    this.busyClipId,
  });

  final List<CatalogClip> clips;
  final ValueChanged<CatalogClip>? onLocate;
  final ValueChanged<CatalogClip>? onSearch;
  final ValueChanged<CatalogClip>? onRemove;
  final bool showActions;
  final Future<File?>? Function(CatalogClip)? cachedCover;
  final int? busyClipId;

  @override
  State<MissingClipsSection> createState() => _MissingClipsSectionState();
}

class _MissingClipsSectionState extends State<MissingClipsSection> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final clips = widget.clips;
    if (clips.isEmpty) return const SliverToBoxAdapter();

    final accent = _missingClipAccent(theme);
    final toggleLabel = _expanded
        ? l10n.highlightsCollapseSection
        : l10n.highlightsExpandSection;
    final onLocate = widget.busyClipId == null ? widget.onLocate : null;
    final onSearch = widget.busyClipId == null ? widget.onSearch : null;
    final onRemove = widget.busyClipId == null ? widget.onRemove : null;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
            child: Row(
              children: [
                Semantics(
                  label: toggleLabel,
                  expanded: _expanded,
                  child: RippleIcon(
                    size: 19,
                    padding: 9,
                    borderRadius: BorderRadius.circular(6),
                    background: theme.surfaceTertiary,
                    onTap: () => setState(() => _expanded = !_expanded),
                    iconWidget: PunkIcon(
                      _expanded
                          ? PunkGlyph.chevronDown
                          : PunkGlyph.chevronRight,
                      size: 19,
                      color: accent,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          l10n.highlightsMissingClips,
                          style: TextStyle(
                            color: accent,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        l10n.highlightsFolderVideoCount(clips.length),
                        style: TextStyle(color: accent, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            sliver: SliverList.separated(
              itemCount: clips.length,
              addSemanticIndexes: false,
              findItemIndexCallback: (key) {
                if (key is! ValueKey<int>) return null;
                final index = clips.indexWhere((clip) => clip.id == key.value);
                return index < 0 ? null : index;
              },
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final clip = clips[index];
                return _MissingClipCard(
                  key: ValueKey(clip.id),
                  clip: clip,
                  cover: widget.cachedCover?.call(clip),
                  busy: clip.id == widget.busyClipId,
                  showActions: widget.showActions,
                  onLocate: onLocate == null ? null : () => onLocate(clip),
                  onSearch: onSearch == null ? null : () => onSearch(clip),
                  onRemove: onRemove == null ? null : () => onRemove(clip),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _MissingClipCard extends StatelessWidget {
  const _MissingClipCard({
    super.key,
    required this.clip,
    required this.cover,
    required this.busy,
    required this.showActions,
    required this.onLocate,
    required this.onSearch,
    required this.onRemove,
  });

  final CatalogClip clip;
  final Future<File?>? cover;
  final bool busy;
  final bool showActions;
  final VoidCallback? onLocate;
  final VoidCallback? onSearch;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final file = File(clip.path);
    final name = file.uri.pathSegments.last;
    final details = Row(
      children: [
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
        const SizedBox(width: 10),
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
              if (clip.rating != null || clip.tags.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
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
          color: theme.galleryCardSurface,
          border: Border.all(color: theme.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (!showActions) return details;
              final inline =
                  constraints.maxWidth >= 600 &&
                  MediaQuery.textScalerOf(context).scale(12) <= 15;
              if (inline) {
                return Row(
                  children: [
                    Expanded(child: details),
                    const SizedBox(width: 14),
                    actions,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [details, const SizedBox(height: 6), actions],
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
                  const SizedBox(width: 6),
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
                const SizedBox(width: 5),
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
            colors: [theme.inputBackground, theme.surfaceSecondary],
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
