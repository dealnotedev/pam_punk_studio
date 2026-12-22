import 'dart:io';
import 'dart:isolate';

import 'package:gap/gap.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import '../../l10n/l10n.dart';
import '../platform/windows/disk_space.dart';
import 'library_section.dart';

class LibrarySidebar extends StatelessWidget {
  const LibrarySidebar({
    super.key,
    required this.selected,
    required this.counts,
    required this.onSelected,
    required this.compact,
    required this.storagePath,
  });

  final LibrarySection selected;
  final Map<LibrarySection, int> counts;
  final ValueChanged<LibrarySection> onSelected;
  final bool compact;
  final String? storagePath;

  static const _destinations = {
    LibrarySection.all: PunkGlyph.videoLibrary,
    LibrarySection.unseen: PunkGlyph.recent,
    LibrarySection.rated: PunkGlyph.favorite,
    LibrarySection.sessions: PunkGlyph.speedTime,
    LibrarySection.exports: PunkGlyph.upload,
  };

  // One width keeps both columns aligned even when only one count is large.
  double get _badgeWidth =>
      _destinations.keys.any((section) => (counts[section] ?? 0) >= 1000)
      ? 35
      : 25;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(12, compact ? 12 : 22, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Semantics(
                    header: true,
                    child: Text(
                      context.l10n.libraryTitle.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.textColorSecondary,
                        fontSize: 11,
                        letterSpacing: 1.3,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const Gap(12),
              ],
              for (final entry in _destinations.entries) ...[
                _item(context, entry.key, entry.value),
                const Gap(4),
              ],
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Divider(height: 1, color: theme.border),
            Padding(
              padding: const EdgeInsets.all(12),
              child: _item(
                context,
                LibrarySection.sources,
                PunkGlyph.folderOpen,
              ),
            ),
            if (storagePath case final path? when Platform.isWindows)
              _Storage(key: ValueKey(path), path: path, compact: compact),
          ],
        ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.surfaceSecondary,
        border: Border(right: BorderSide(color: theme.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Keep Sources pinned unless the window is too short for all rows.
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final minHeight = compact
              ? 360
              : 430 * scale.clamp(1, double.infinity);
          if (constraints.maxHeight >= minHeight) return content;
          return SingleChildScrollView(
            primary: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: content,
            ),
          );
        },
      ),
    );
  }

  Widget _item(BuildContext context, LibrarySection section, PunkGlyph glyph) {
    final theme = Theme.of(context);
    final active = section == selected;
    final label = section.label(context);
    final count = counts[section];
    final unseen = section == LibrarySection.unseen && (count ?? 0) > 0;
    final accent = theme.accentColor;
    final foreground = active
        ? theme.textColorPrimary
        : theme.textColorSecondary;
    final icon = PunkIcon(
      glyph,
      size: compact ? 21 : 17,
      color: active ? accent : foreground,
    );
    final tile = compact
        ? SizedBox(
            height: 44,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                icon,
                if (section != LibrarySection.sources && count != null) ...[
                  const Gap(8),
                  _badge(context, count, active: active, unseen: unseen),
                ],
              ],
            ),
          )
        : Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                icon,
                const Gap(10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 14,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                ),
                const Gap(6),
                if (section == LibrarySection.sources)
                  PunkIcon(PunkGlyph.chevronRight, size: 14, color: foreground)
                else if (count != null)
                  _count(
                    count,
                    active ? accent : foreground,
                    unseen ? theme.colorScheme.secondary : null,
                  ),
              ],
            ),
          );
    const radius = BorderRadius.all(Radius.circular(6));
    return Semantics(
      container: true,
      button: true,
      selected: active,
      inMutuallyExclusiveGroup: true,
      label: label,
      value: count?.toString(),
      child: Material(
        color: active ? accent.withValues(alpha: .20) : Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: radius,
          focusColor: theme.colorScheme.secondary.withValues(alpha: .22),
          hoverColor: accent.withValues(alpha: .10),
          onTap: () => onSelected(section),
          child: ExcludeSemantics(
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                if (active && !compact)
                  ColoredBox(
                    color: accent,
                    child: const SizedBox(width: 3, height: 21),
                  ),
                tile,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _badge(
    BuildContext context,
    int count, {
    required bool active,
    required bool unseen,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (background, foreground) = switch ((unseen, active)) {
      (true, _) => (scheme.secondary, scheme.onSecondary),
      (_, true) => (scheme.primary, scheme.onPrimary),
      _ => (theme.buttonColorAlternative, theme.textColorPrimary),
    };
    return Container(
      width: _badgeWidth,
      height: 17,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(5),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          count < 100000
              ? '$count'
              : NumberFormat.compact(locale: context.l10n.localeName)
                    .format(count),
          style: TextStyle(
            color: foreground,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _count(int count, Color foreground, Color? highlight) => Container(
    constraints: const BoxConstraints(maxWidth: 70),
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: highlight?.withValues(alpha: .11),
      borderRadius: BorderRadius.circular(4),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        '$count',
        style: TextStyle(
          fontSize: 12,
          color: highlight ?? foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

Future<DiskSpace?> _readSpace(String path) => Isolate.run(() {
  // The default export folder is created only on the first export.
  var directory = Directory(path).absolute;
  while (!directory.existsSync()) {
    final parent = directory.parent;
    if (directory.path == parent.path) return null;
    directory = parent;
  }
  return diskSpace(directory);
});

class _Storage extends StatefulWidget {
  const _Storage({super.key, required this.path, required this.compact});

  final String path;
  final bool compact;

  @override
  State<_Storage> createState() => _StorageState();
}

class _StorageState extends State<_Storage> {
  late Future<DiskSpace?> _space = _readSpace(widget.path);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => setState(() => _space = _readSpace(widget.path)),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _space,
    builder: (context, snapshot) {
      final space = snapshot.data;
      if (space == null || space.totalBytes <= 0) {
        return const SizedBox.shrink();
      }
      final theme = Theme.of(context);
      final l10n = context.l10n;
      final drive = RegExp(r'^[A-Za-z]:').stringMatch(widget.path);
      final label = drive == null
          ? l10n.libraryStorage
          : '${l10n.libraryStorage} ($drive)';
      final mib = space.availableBytes / (1 << 20);
      final free = l10n.libraryFreeSpace(
        mib < 1024
            ? '${mib.floor()} MiB'
            : '${(mib / 1024).toStringAsFixed(1)} GiB',
      );
      final used = (1 - space.availableBytes / space.totalBytes).clamp(
        0.0,
        1.0,
      );
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Tooltip(
          message: '${widget.path}\n$free',
          excludeFromSemantics: true,
          child: Semantics(
            label: '$label, $free',
            excludeSemantics: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.compact) ...[
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 4,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color: theme.textColorPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        free,
                        style: TextStyle(
                          color: theme.textColorSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const Gap(8),
                ],
                SizedBox(height: 6, child: PunkProgressBar(value: used)),
              ],
            ),
          ),
        ),
      );
    },
  );
}
