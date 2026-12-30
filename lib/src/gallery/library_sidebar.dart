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
    LibrarySection.projects: PunkGlyph.layers,
    LibrarySection.exports: PunkGlyph.upload,
  };

  // One width keeps both columns aligned even when only one count is large.
  double get _badgeWidth =>
      _destinations.keys.any((section) => (counts[section] ?? 0) >= 1000)
      ? 35
      : 25;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => PunkScrollView(
      child: SingleChildScrollView(
        primary: false,
        // Pin Sources to the bottom until the menu outgrows the window.
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: _content(context, dense: constraints.maxHeight < 540),
        ),
      ),
    ),
  );

  Widget _content(BuildContext context, {required bool dense}) {
    final theme = Theme.of(context);
    final inset = compact ? 10.0 : 18.0;
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            inset,
            compact || dense ? 12 : 32,
            inset,
            dense ? 2 : 12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Semantics(
                    header: true,
                    child: Text(
                      context.l10n.libraryTitle.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.textColorSecondary,
                        fontSize: 13,
                        letterSpacing: 1.7,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                Gap(dense ? 8 : 18),
              ],
              for (final entry in _destinations.entries) ...[
                _item(context, entry.key, entry.value, dense),
                Gap(dense ? 4 : 12),
              ],
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: PunkDivider(height: dense ? 6 : 14),
            ),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: inset,
                vertical: dense ? 6 : 14,
              ),
              child: _item(
                context,
                LibrarySection.sources,
                PunkGlyph.folderOpen,
                dense,
              ),
            ),
            if (storagePath case final path? when Platform.isWindows)
              _Storage(key: ValueKey(path), path: path, compact: compact),
          ],
        ),
      ],
    );
  }

  Widget _item(
    BuildContext context,
    LibrarySection section,
    PunkGlyph glyph,
    bool dense,
  ) {
    final theme = Theme.of(context);
    final active = section == selected;
    final label = section.label(context);
    final count = counts[section];
    final unseen = section == LibrarySection.unseen && (count ?? 0) > 0;
    final accent = theme.accentColor;
    final foreground = active ? accent : theme.textColorSecondary;
    final icon = PunkIcon(glyph, size: compact ? 21 : 19, color: foreground);
    final tile = compact
        ? SizedBox(
            height: dense ? 40 : 48,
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
            constraints: BoxConstraints(minHeight: dense ? 40 : 50),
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
                      fontSize: 15,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                ),
                const Gap(6),
                if (section == LibrarySection.sources)
                  PunkIcon(PunkGlyph.chevronRight, size: 14, color: foreground)
                else if (count != null)
                  _count(count, foreground),
              ],
            ),
          );
    return Semantics(
      container: true,
      button: true,
      selected: active,
      inMutuallyExclusiveGroup: true,
      label: label,
      value: count?.toString(),
      child: PunkAction(
        depth: PunkDepth.flat,
        radius: 15,
        selected: active,
        onTap: () => onSelected(section),
        child: ExcludeSemantics(child: tile),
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

  Widget _count(int count, Color foreground) => Container(
    constraints: const BoxConstraints(maxWidth: 70),
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        '$count',
        style: TextStyle(
          fontSize: 14,
          color: foreground,
          fontWeight: FontWeight.w700,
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
      onResume: () => setState(() {
        _space = _readSpace(widget.path);
      }),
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
        padding: EdgeInsets.fromLTRB(
          widget.compact ? 14 : 30,
          4,
          widget.compact ? 14 : 30,
          28,
        ),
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
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        NumberFormat.percentPattern(l10n.localeName)
                            .format(used),
                        style: TextStyle(
                          color: theme.textColorSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const Gap(12),
                ],
                SizedBox(height: 9, child: PunkProgressBar(value: used)),
                if (!widget.compact) ...[
                  const Gap(9),
                  Text(
                    free,
                    style: TextStyle(
                      color: theme.textColorSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}
