import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'listener_ui/buttons.dart';
import 'listener_ui/ripple_icon.dart';
import 'listener_ui/themes.dart';

class HighlightsGallery extends StatefulWidget {
  const HighlightsGallery({
    super.key,
    required this.onOpen,
    this.selectedPath,
    this.selection,
    this.initialFolder,
    this.onFolderChanged,
    this.loadCover,
    this.onPickVideo,
    this.showGrid = false,
    this.enabled = true,
  });

  static const videoExtensions = [
    'mp4',
    'mkv',
    'mov',
    'avi',
    'webm',
    'm4v',
    'wmv',
    'mpeg',
    'mpg',
    'mts',
    'm2ts',
    'ts',
    'flv',
  ];

  static bool accepts(String path) {
    final name = _fileName(path);
    final dot = name.lastIndexOf('.');
    return dot >= 0 &&
        videoExtensions.contains(name.substring(dot + 1).toLowerCase());
  }

  final ValueChanged<String> onOpen;
  final String? selectedPath;
  final ValueListenable<String?>? selection;
  final String? initialFolder;
  final ValueChanged<String>? onFolderChanged;
  final Future<File?> Function(String path)? loadCover;
  final VoidCallback? onPickVideo;
  final bool showGrid;
  final bool enabled;

  @override
  State<HighlightsGallery> createState() => _HighlightsGalleryState();
}

typedef _HighlightClip = ({
  String path,
  String name,
  String game,
  DateTime modified,
  int size,
});

class _HighlightsGalleryState extends State<HighlightsGallery> {
  static const _refreshInterval = Duration(seconds: 5);
  static const _recordingCooldown = Duration(seconds: 4);
  static const _coverCacheSize = 64;
  static const _sidebarDecodeWidth = 560;
  static const _coverAspectRatio = 16 / 9;
  static const _captionPadding = EdgeInsets.fromLTRB(10, 7, 10, 9);
  static const _captionGap = 2.0;
  static const _clipNameSize = 14.0;
  static const _clipMetadataSize = 12.0;
  static const _captionTextHeight = 1.35;

  final _covers = <_HighlightClip, Future<File?>>{};
  Future<void> _coverQueue = Future<void>.value();
  List<_HighlightClip> _clips = const [];
  String? _customFolder;
  String? _visibleFolder;
  bool _hasUnreadableFolders = false;
  bool _initialScan = true;
  bool _scanning = false;
  bool _choosingFolder = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _customFolder = widget.initialFolder;
    unawaited(_scan());
    _timer = Timer.periodic(_refreshInterval, (_) => unawaited(_scan()));
  }

  @override
  void didUpdateWidget(covariant HighlightsGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loadCover != widget.loadCover) _covers.clear();
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  List<String> _defaultFolders() {
    final localAppData = Platform.environment['LOCALAPPDATA'];
    final temp = Platform.environment['TEMP'];
    final separator = Platform.pathSeparator;
    final localFolder = localAppData == null || localAppData.isEmpty
        ? null
        : '$localAppData${separator}Temp${separator}Highlights';
    final tempFolder = temp == null || temp.isEmpty
        ? null
        : '$temp${separator}Highlights';
    return [
      ?localFolder,
      if (tempFolder != null && !_samePath(tempFolder, localFolder)) tempFolder,
    ];
  }

  Future<void> _scan() async {
    if (_scanning) return;
    _scanning = true;
    final customFolder = _customFolder;
    final folders = customFolder == null ? _defaultFolders() : [customFolder];
    final cutoff = DateTime.now().subtract(_recordingCooldown);
    final clips = <_HighlightClip>[];
    final scannedFolders = <String>[];
    String? visibleFolder;
    var hasUnreadableFolders = false;

    try {
      for (final folder in folders) {
        final root = Directory(folder).absolute;
        try {
          if (!await root.exists()) continue;
          var resolvedPath = root.path;
          try {
            resolvedPath = await root.resolveSymbolicLinks();
          } on FileSystemException {
            // The directory may still be readable through its original path.
          }
          if (scannedFolders.any((path) => _samePath(path, resolvedPath))) {
            continue;
          }
          scannedFolders.add(resolvedPath);
          visibleFolder ??= root.path;
          await for (final entry in root.list(
            recursive: true,
            followLinks: false,
          )) {
            if (!mounted) return;
            if (entry is! File || !HighlightsGallery.accepts(entry.path)) {
              continue;
            }
            final stat = await entry.stat();
            if (stat.type != FileSystemEntityType.file ||
                stat.size == 0 ||
                stat.modified.isAfter(cutoff)) {
              continue;
            }
            final parent = entry.parent.path;
            clips.add((
              path: entry.path,
              name: _fileName(entry.path),
              game: _samePath(root.path, parent) ? '' : _fileName(parent),
              modified: stat.modified,
              size: stat.size,
            ));
          }
        } on FileSystemException {
          hasUnreadableFolders = true;
        }
      }
    } finally {
      _scanning = false;
    }

    if (!mounted) return;
    if (customFolder != _customFolder) {
      unawaited(_scan());
      return;
    }
    clips.sort((a, b) {
      final timeOrder = b.modified.compareTo(a.modified);
      return timeOrder == 0 ? a.path.compareTo(b.path) : timeOrder;
    });
    if (!_initialScan &&
        _visibleFolder == visibleFolder &&
        _hasUnreadableFolders == hasUnreadableFolders &&
        listEquals(_clips, clips)) {
      return;
    }
    setState(() {
      _clips = clips;
      _visibleFolder = visibleFolder;
      _hasUnreadableFolders = hasUnreadableFolders;
      _initialScan = false;
    });
  }

  Future<void> _chooseFolder() async {
    setState(() => _choosingFolder = true);
    try {
      final selected = await getDirectoryPath(initialDirectory: _visibleFolder);
      if (!mounted || selected == null || _samePath(selected, _customFolder)) {
        return;
      }
      setState(() {
        _customFolder = selected;
        _visibleFolder = null;
        _clips = const [];
        _initialScan = true;
        _covers.clear();
      });
      widget.onFolderChanged?.call(selected);
      unawaited(_scan());
    } catch (_) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.highlightsFolderPickerError)));
    } finally {
      if (mounted) setState(() => _choosingFolder = false);
    }
  }

  Future<File?>? _coverFor(_HighlightClip clip) {
    final load = widget.loadCover;
    if (load == null) return null;

    final cached = _covers.remove(clip);
    if (cached != null) return _covers[clip] = cached;
    if (_covers.length >= _coverCacheSize) {
      _covers.remove(_covers.keys.first);
    }

    late final Future<File?> cover;
    cover = _coverQueue.then<File?>((_) async {
      if (!mounted || !identical(_covers[clip], cover)) return null;
      try {
        return await load(clip.path);
      } catch (_) {
        return null;
      }
    });
    _coverQueue = cover.then<void>((_) {});
    return _covers[clip] = cover;
  }

  Widget _buildCover(BuildContext context, _HighlightClip clip) {
    final theme = Theme.of(context);
    final placeholder = Center(
      child: Icon(
        Icons.movie_outlined,
        size: 28,
        color: theme.textColorSecondary,
      ),
    );
    return ColoredBox(
      color: theme.inputBackground,
      child: FutureBuilder<File?>(
        key: ValueKey(clip),
        future: _coverFor(clip),
        builder: (context, snapshot) {
          final cover = snapshot.data;
          if (cover == null) return placeholder;
          return Image.file(
            cover,
            fit: BoxFit.cover,
            // Keep the decoded image key independent of the window size.
            cacheWidth: widget.showGrid ? null : _sidebarDecodeWidth,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            errorBuilder: (context, error, stackTrace) => placeholder,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final folder = _visibleFolder ?? _customFolder;
    final title = Semantics(
      header: true,
      child: Text(
        l10n.highlightsTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: widget.showGrid ? 20 : 17,
          fontWeight: FontWeight.w800,
          color: theme.textColorPrimary,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: theme.dividerColor, width: 0.5),
            ),
          ),
          child: Padding(
            padding: widget.showGrid
                ? const EdgeInsets.fromLTRB(16, 12, 12, 12)
                : const EdgeInsets.fromLTRB(12, 9, 8, 9),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final pickVideo = widget.showGrid ? widget.onPickVideo : null;
                final labeledOpen =
                    constraints.maxWidth >= 440 &&
                    MediaQuery.textScalerOf(context).scale(12) <= 18;
                return Row(
                  children: [
                    Icon(
                      Icons.video_library_outlined,
                      size: 18,
                      color: theme.colorScheme.secondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (folder == null || _customFolder != null)
                            title
                          else
                            Tooltip(message: folder, child: title),
                          if (folder != null && _customFolder != null)
                            Tooltip(
                              message: folder,
                              child: Text(
                                _fileName(folder),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.textColorSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (pickVideo != null) ...[
                      if (labeledOpen)
                        CustomButton(
                          text: l10n.openVideo,
                          tooltip: l10n.openVideoTooltip,
                          style: CustomButtonStyle.secondary,
                          prefixIcon: Icons.video_file_outlined,
                          onTap: widget.enabled ? pickVideo : null,
                        )
                      else
                        RippleIcon(
                          tooltip: l10n.openVideoTooltip,
                          size: 16,
                          padding: 6,
                          borderRadius: BorderRadius.circular(8),
                          onTap: widget.enabled ? pickVideo : null,
                          iconWidget: Icon(
                            Icons.video_file_outlined,
                            size: 16,
                            color: theme.textColorPrimary,
                          ),
                        ),
                      const SizedBox(width: 5),
                    ],
                    RippleIcon(
                      tooltip: l10n.highlightsChooseFolder,
                      size: 16,
                      padding: 6,
                      borderRadius: BorderRadius.circular(8),
                      onTap: widget.enabled && !_choosingFolder
                          ? _chooseFolder
                          : null,
                      iconWidget: Icon(
                        Icons.folder_open_outlined,
                        size: 16,
                        color: theme.textColorPrimary,
                      ),
                    ),
                    RippleIcon(
                      tooltip: l10n.highlightsRefresh,
                      size: 16,
                      padding: 6,
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => unawaited(_scan()),
                      iconWidget: Icon(
                        Icons.refresh,
                        size: 16,
                        color: theme.textColorPrimary,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        if (_hasUnreadableFolders && _clips.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Text(
              l10n.highlightsUnreadableFolders,
              style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
            ),
          ),
        Expanded(child: _buildClips(context)),
      ],
    );
  }

  Widget _buildClips(BuildContext context) {
    if (_clips.isEmpty) return _buildEmpty(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final titleHeight = (textScaler.scale(_clipNameSize) * _captionTextHeight)
        .ceilToDouble();
    final metadataHeight =
        (textScaler.scale(_clipMetadataSize) * _captionTextHeight)
            .ceilToDouble();
    final captionHeight =
        titleHeight + metadataHeight + _captionGap + _captionPadding.vertical;
    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = EdgeInsets.all(widget.showGrid ? 14 : 10);
        final gap = widget.showGrid ? 12.0 : 9.0;
        final available = (constraints.maxWidth - padding.horizontal).clamp(
          1.0,
          double.infinity,
        );
        final columns = widget.showGrid
            ? (available / 275).floor().clamp(1, 7)
            : 1;
        final width = (available - (columns - 1) * gap) / columns;
        return GridView.builder(
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: gap,
            mainAxisExtent: width / _coverAspectRatio + captionHeight,
          ),
          itemCount: _clips.length,
          findChildIndexCallback: _clipIndex,
          itemBuilder: (context, index) => _buildClip(
            context,
            _clips[index],
            titleHeight: titleHeight,
            metadataHeight: metadataHeight,
          ),
        );
      },
    );
  }

  int? _clipIndex(Key key) {
    if (key is! ValueKey<String>) return null;
    final index = _clips.indexWhere((clip) => clip.path == key.value);
    return index < 0 ? null : index;
  }

  Widget _buildEmpty(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    if (_initialScan) {
      return Center(
        child: SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: theme.accentColor,
          ),
        ),
      );
    }
    final missingFolder = _visibleFolder == null;
    final message = _hasUnreadableFolders
        ? l10n.highlightsUnreadableFolders
        : missingFolder
        ? l10n.highlightsChooseNvidiaFolder
        : l10n.highlightsAutomaticUpdates;
    final color = _hasUnreadableFolders
        ? theme.colorScheme.error
        : theme.textColorSecondary;
    final icon = _hasUnreadableFolders
        ? Icons.warning_amber_rounded
        : Icons.video_library_outlined;
    final style = TextStyle(fontSize: 13, color: color);
    if (widget.showGrid) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _GalleryEmblem(
                icon: icon,
                tint: _hasUnreadableFolders ? color : theme.accentColor,
              ),
              const SizedBox(height: 12),
              Text(
                l10n.highlightsEmpty,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: theme.textColorPrimary,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(message, textAlign: TextAlign.center, style: style),
              if (widget.onPickVideo != null) ...[
                const SizedBox(height: 4),
                Text(
                  l10n.highlightsDropVideoHint,
                  textAlign: TextAlign.center,
                  style: style,
                ),
              ],
              if (missingFolder) ...[
                const SizedBox(height: 14),
                CustomButton(
                  text: l10n.highlightsChooseFolder,
                  style: CustomButtonStyle.secondary,
                  prefixIcon: Icons.folder_open_outlined,
                  onTap: widget.enabled && !_choosingFolder
                      ? _chooseFolder
                      : null,
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(message, style: style)),
        ],
      ),
    );
  }

  Widget _buildClip(
    BuildContext context,
    _HighlightClip clip, {
    required double titleHeight,
    required double metadataHeight,
  }) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatShortDate(clip.modified);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(clip.modified),
    );
    final recordedAt = l10n.highlightsRecordedAt(date, time);
    final subtitle = clip.game.isEmpty
        ? recordedAt
        : l10n.highlightsClipMetadata(clip.game, recordedAt);
    const radius = BorderRadius.all(Radius.circular(8));
    final caption = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: titleHeight,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              clip.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: _clipNameSize,
                fontWeight: FontWeight.w700,
                color: theme.textColorPrimary,
              ),
            ),
          ),
        ),
        const SizedBox(height: _captionGap),
        SizedBox(
          height: metadataHeight,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: _clipMetadataSize,
                color: theme.textColorSecondary,
              ),
            ),
          ),
        ),
      ],
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _buildCover(context, clip)),
        Padding(padding: _captionPadding, child: caption),
      ],
    );
    final VoidCallback? open = widget.enabled
        ? () => widget.onOpen(clip.path)
        : null;
    Widget decorate(String? path, Widget child) {
      final selected = _samePath(clip.path, path);
      return Semantics(
        button: true,
        enabled: widget.enabled,
        selected: selected,
        onTap: open,
        child: Material(
          color: theme.galleryCardSurface,
          shape: const RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              child,
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: radius,
                    onTap: open,
                    canRequestFocus: widget.enabled,
                    excludeFromSemantics: true,
                    focusColor: theme.colorScheme.secondary.withValues(
                      alpha: 0.23,
                    ),
                    hoverColor: theme.accentColor.withValues(alpha: 0.11),
                  ),
                ),
              ),
              if (selected)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 3,
                  child: IgnorePointer(
                    child: ColoredBox(color: theme.accentColor),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final selection = widget.selection;
    return KeyedSubtree(
      key: ValueKey(clip.path),
      child: selection == null
          ? decorate(widget.selectedPath, content)
          : ValueListenableBuilder<String?>(
              valueListenable: selection,
              child: content,
              builder: (context, path, child) => decorate(path, child!),
            ),
    );
  }
}

class _GalleryEmblem extends StatelessWidget {
  const _GalleryEmblem({required this.icon, required this.tint});

  final IconData icon;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const corners = BorderRadius.only(
      topRight: Radius.circular(16),
      bottomLeft: Radius.circular(16),
    );
    final secondary = theme.colorScheme.secondary;
    return SizedBox(
      width: 124,
      height: 84,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.rotate(
            angle: -0.20,
            child: SizedBox(
              width: 92,
              height: 57,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: secondary.withValues(alpha: 0.10),
                  shape: BeveledRectangleBorder(
                    borderRadius: corners,
                    side: BorderSide(color: secondary.withValues(alpha: 0.62)),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 82,
            height: 56,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [theme.accentSubtle, theme.inputBackground],
                ),
                shape: BeveledRectangleBorder(
                  borderRadius: corners,
                  side: BorderSide(color: tint.withValues(alpha: 0.78)),
                ),
              ),
              child: Icon(icon, size: 28, color: tint),
            ),
          ),
        ],
      ),
    );
  }
}

String _fileName(String path) => path.split(RegExp(r'[/\\]')).last;

bool _samePath(String first, String? second) {
  if (second == null) return false;
  if (!Platform.isWindows) return first == second;
  String normalize(String path) => path.replaceAll('/', r'\').toLowerCase();
  return normalize(first) == normalize(second);
}
