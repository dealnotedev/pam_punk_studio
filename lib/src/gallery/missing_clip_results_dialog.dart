import 'dart:io';

import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/punk_dialog.dart';
import '../app/ui/themes.dart';
import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import '../catalog/project_summary.dart';
import 'gameplay_recording_library.dart';
import 'missing_clip_search.dart';

// Four folder rows and their heading fit between the two fixed separators.
// Rows can grow for long paths and larger text.
const _rowHeight = 68.0;
const _dividerHeight = 1.0;
const _edgeWidth = 1.5;

/// The search has already committed the unique matches. Closing this dialog
/// only leaves outstanding choices for a later search.
Future<void> showMissingClipResults(
  BuildContext context, {
  required int total,
  required List<MissingClipMatch> relinked,
  required Map<CatalogClip, List<MissingClipMatch>> choices,
  required Future<RecordingFolderCoverage> Function(String path) folderCoverage,
  required Future<void> Function(String path) addFolder,
  required Future<bool> Function(CatalogClip clip, MissingClipMatch match)
  useFile,
  Map<ClipFileKey, List<String>> tags = const {},
  Map<ClipFileKey, ProjectSummary> projects = const {},
}) async {
  final folders = <String, _ResultFolder>{};
  final destinations = <ClipFileKey, _ResultFolder>{};
  for (final match in relinked.followedBy(
    choices.values.expand((list) => list),
  )) {
    final path = File(match.path).parent.path;
    destinations[match.key] = folders.putIfAbsent(
      clipPathKey(path),
      () => _ResultFolder(path),
    );
  }
  Future<void> refreshFolders() async {
    await Future.wait(
      folders.values.map((folder) async {
        try {
          folder.coverage = await folderCoverage(folder.path);
        } catch (error) {
          // Do not propose adding a source if its exclusions are unknown.
          debugPrint('Could not check recording folder: $error');
          folder.coverage = RecordingFolderCoverage.excluded;
        }
      }),
    );
  }

  await refreshFolders();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _ResultsDialog(
      total: total,
      relinked: relinked,
      choices: choices,
      destinations: destinations,
      tags: tags,
      projects: projects,
      useFile: useFile,
      addFolder: (path) async {
        await addFolder(path);
        // Adding a parent can cover other suggestions and candidate files.
        await refreshFolders();
      },
    ),
  );
}

class _ResultFolder {
  _ResultFolder(this.path);
  final String path;
  late RecordingFolderCoverage coverage;
  bool added = false;
}

class _ResultsDialog extends StatefulWidget {
  const _ResultsDialog({
    required this.total,
    required this.relinked,
    required this.choices,
    required this.destinations,
    required this.tags,
    required this.projects,
    required this.useFile,
    required this.addFolder,
  });

  final int total;
  final List<MissingClipMatch> relinked;
  final Map<CatalogClip, List<MissingClipMatch>> choices;
  final Map<ClipFileKey, _ResultFolder> destinations;
  final Map<ClipFileKey, List<String>> tags;
  final Map<ClipFileKey, ProjectSummary> projects;
  final Future<bool> Function(CatalogClip, MissingClipMatch) useFile;
  final Future<void> Function(String) addFolder;

  @override
  State<_ResultsDialog> createState() => _ResultsDialogState();
}

class _ResultsDialogState extends State<_ResultsDialog> {
  final _scroll = ScrollController();
  late final _linked = widget.relinked.map((match) => match.key).toSet();
  late final _choices = Map.of(widget.choices);
  Object? _working;
  Object? _failed;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _apply(Object id, Future<bool> Function() action) async {
    if (_working != null) return;
    setState(() {
      _working = id;
      _failed = null;
    });
    var success = false;
    try {
      success = await action();
    } catch (error) {
      debugPrint('Could not apply a missing clip result: $error');
    } finally {
      if (mounted) {
        setState(() {
          _working = null;
          if (!success) _failed = id;
        });
      }
    }
  }

  Future<bool> _choose(CatalogClip clip, MissingClipMatch match) async {
    if (!await widget.useFile(clip, match)) return false;
    _linked.add(match.key);
    _choices.remove(clip);
    // A candidate can match more than one original. Never reuse it, or
    // assume the last remaining candidate is the right one.
    _choices.updateAll(
      (_, files) => [
        for (final file in files)
          if (file.key != match.key) file,
      ],
    );
    _choices.removeWhere((_, files) => files.isEmpty);
    return true;
  }

  List<Widget> _sections(BuildContext context) {
    final l10n = context.l10n;
    final sections = <Widget>[];
    for (final entry in _choices.entries) {
      final clip = entry.key;
      final original = File(clip.path);
      sections.add(
        _ResultSection(
          key: ValueKey(clip.key),
          heading: _Heading(
            title: original.uri.pathSegments.last,
            subtitle: l10n.missingPreviouslyIn(original.parent.path),
          ),
          count: entry.value.length,
          builder: (_, index) {
            final match = entry.value[index];
            final folder = widget.destinations[match.key]!;
            final tagCount = widget.tags[match.key]?.length ?? 0;
            final projectCount =
                widget.projects[match.key]?.projects.length ?? 0;
            final id = (clip.key, match.key);
            return _FolderRow(
              path: folder.path,
              description: [
                folder.coverage == RecordingFolderCoverage.included
                    ? l10n.missingInLibrary
                    : l10n.missingOutsideLibrary,
                if (tagCount > 0) l10n.missingTagCount(tagCount),
                if (projectCount > 0) l10n.missingProjectCount(projectCount),
              ].join(' · '),
              action: l10n.missingUseFile,
              onTap: _working == null
                  ? () => _apply(id, () => _choose(clip, match))
                  : null,
              loading: _working == id,
              error: _failed == id
                  ? l10n.highlightsMissingClipRelinkError
                  : null,
            );
          },
        ),
      );
    }
    final folders = <_ResultFolder, int>{};
    for (final key in _linked) {
      final folder = widget.destinations[key]!;
      if (folder.added || folder.coverage == RecordingFolderCoverage.outside) {
        folders[folder] = (folders[folder] ?? 0) + 1;
      }
    }
    final entries = folders.entries.toList();
    final outside = folders.keys.where((folder) => !folder.added).length;
    if (entries.isNotEmpty) {
      sections.add(
        _ResultSection(
          heading: outside == 0
              ? null
              : _Heading(
                  title: l10n.missingOutsideFolders(outside),
                  subtitle: l10n.missingFolderHint,
                ),
          count: entries.length,
          builder: (_, index) {
            final entry = entries[index];
            final folder = entry.key;
            return _FolderRow(
              path: folder.path,
              description: l10n.clipTagFilterCount(entry.value),
              action: folder.added ? null : l10n.missingAddFolder,
              onTap: _working == null
                  ? () => _apply(folder, () async {
                      await widget.addFolder(folder.path);
                      folder.added = true;
                      return true;
                    })
                  : null,
              loading: _working == folder,
              error: _failed == folder ? l10n.highlightsAddFolderError : null,
            );
          },
        ),
      );
    }
    return sections;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final count = _linked.length;
    final left = widget.total - count;
    final title = left == 0 || count == 0
        ? l10n.missingAllRelinked(count)
        : l10n.missingFoundCount(count, widget.total);
    final hint = switch (_choices.length) {
      0 => left > 0 ? l10n.missingStillMissing(left) : null,
      1 => l10n.missingChooseMatch,
      _ => l10n.missingChooseMatches,
    };
    final sections = _sections(context);
    final edge = BorderSide(color: theme.border, width: _edgeWidth);
    return PopScope(
      canPop: _working == null,
      child: PunkDialogSurface(
        maxWidth: 600,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              namesRoute: true,
              liveRegion: true,
              child: _Heading(title: title, subtitle: hint, primary: true),
            ),
            if (sections.isNotEmpty)
              Flexible(
                child: Container(
                  constraints: const BoxConstraints(
                    maxHeight: 5 * _rowHeight - _dividerHeight + 2 * _edgeWidth,
                  ),
                  decoration: BoxDecoration(
                    color: theme.surfaceTertiary,
                    border: Border(top: edge, bottom: edge),
                  ),
                  child: Scrollbar(
                    controller: _scroll,
                    thumbVisibility: true,
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: CustomScrollView(
                        controller: _scroll,
                        shrinkWrap: true,
                        slivers: sections,
                      ),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 18),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: CustomButton(
                  text: l10n.editDone,
                  style: CustomButtonStyle.primary,
                  onTap: _working == null ? () => Navigator.pop(context) : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultSection extends StatelessWidget {
  const _ResultSection({
    super.key,
    required this.heading,
    required this.count,
    required this.builder,
  });

  final Widget? heading;
  final int count;
  final IndexedWidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SliverMainAxisGroup(
      slivers: [
        if (heading != null)
          SliverLayoutBuilder(
            builder: (_, bounds) {
              final header = Container(
                color: theme.surfaceTertiary,
                constraints: const BoxConstraints(
                  minHeight: _rowHeight - _dividerHeight,
                ),
                child: heading,
              );
              // Keep the original clip visible while comparing copies. On a
              // short screen allow the entire header to scroll out of the way.
              return bounds.viewportMainAxisExtent >= 220
                  ? PinnedHeaderSliver(child: header)
                  : SliverToBoxAdapter(child: header);
            },
          ),
        SliverList.builder(
          itemCount: count,
          itemBuilder: (context, index) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Divider(
                height: _dividerHeight,
                indent: 22,
                endIndent: 22,
                color: theme.border,
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: _rowHeight - _dividerHeight,
                ),
                child: builder(context, index),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({
    required this.title,
    required this.subtitle,
    this.primary = false,
  });

  final String title;
  final String? subtitle;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 22,
        vertical: primary ? 16 : 10,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              color: theme.textColorPrimary,
              fontSize: primary ? 21 : 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (subtitle case final text?) ...[
            const Gap(4),
            Text(
              text,
              style: TextStyle(color: theme.textColorSecondary, fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.path,
    required this.description,
    required this.action,
    required this.onTap,
    required this.loading,
    required this.error,
  });

  final String path;
  final String description;
  final String? action;
  final VoidCallback? onTap;
  final bool loading;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = Row(
      children: [
        PunkIcon(PunkGlyph.folderOpen, size: 20, color: theme.accentColor),
        const Gap(10),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                path,
                style: TextStyle(
                  color: theme.textColorPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Gap(2),
              Text(
                description,
                style: TextStyle(color: theme.textColorSecondary, fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    );
    final button = action == null
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PunkIcon(PunkGlyph.check, size: 16, color: theme.positiveColor),
              const Gap(6),
              Text(
                context.l10n.missingFolderAdded,
                style: TextStyle(color: theme.positiveColor),
              ),
            ],
          )
        : CustomButton(
            text: action!,
            style: CustomButtonStyle.secondary,
            loading: loading,
            onTap: onTap,
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (_, constraints) => constraints.maxWidth < 350
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [details, const Gap(8), button],
                  )
                : Row(
                    children: [
                      Expanded(child: details),
                      const Gap(12),
                      button,
                    ],
                  ),
          ),
          if (error case final message?) ...[
            const Gap(6),
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                style: TextStyle(color: theme.colorScheme.error, fontSize: 13),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
