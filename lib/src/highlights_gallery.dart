import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'clip_timeline.dart' show timecode;
import 'gallery_hover_playback.dart';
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
    this.homeNotice,
    this.showGrid = false,
    this.enabled = true,
    this.createHoverPlayback,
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
  final Widget? homeNotice;
  final bool showGrid;
  final bool enabled;
  @visibleForTesting
  final GalleryHoverPlayback Function()? createHoverPlayback;

  @override
  State<HighlightsGallery> createState() => _HighlightsGalleryState();
}

typedef _HighlightClip = ({
  String path,
  String name,
  String game,
  DateTime modified,
  int size,
  _HighlightEvent? event,
});

enum _HighlightEvent {
  kill,
  death;

  static final _nvidiaHuntFilename = RegExp(
    r'^hunt\s+showdown(?:\s+1896)?\s+.+\.(hunter killed|player downed)\.dvr\.[^.]+$',
    caseSensitive: false,
  );

  static _HighlightEvent? fromFilename(String name) {
    final label = _nvidiaHuntFilename.firstMatch(name)?.group(1);
    return switch (label?.toLowerCase()) {
      'hunter killed' => kill,
      'player downed' => death,
      _ => null,
    };
  }
}

class _HighlightsGalleryState extends State<HighlightsGallery>
    with WidgetsBindingObserver {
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
  static const _homeCardGap = 12.0;
  static const _homeGridPadding = EdgeInsets.fromLTRB(14, 4, 14, 14);
  static const _homeCardReferenceWidth = 275.0;
  static const _homeCardScale = 1.15;
  static const _singleCardMaxWidth = 550.0;
  static const _seekHitHeight = 24.0;

  final _covers = <_HighlightClip, Future<File?>>{};
  Future<void> _coverQueue = Future<void>.value();
  List<_HighlightClip> _clips = const [];
  String? _customFolder;
  String? _visibleFolder;
  bool _hasUnreadableFolders = false;
  bool _initialScan = true;
  bool _scanning = false;
  bool _choosingFolder = false;
  bool _hoverAllowed = false;
  bool _scrolling = false;
  bool _hoverClearScheduled = false;
  String? _scrubbingPath;
  GalleryHoverPlayback? _hover;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    WidgetsBinding.instance.removeObserver(this);
    _hover?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _clearHover();
    if (widget.showGrid) setState(() {});
  }

  void _clearHover() {
    _scrubbingPath = null;
    _hover?.clear();
  }

  void _clearHoverAfterFrame() {
    if (_hover == null || _hoverClearScheduled) return;
    _hoverClearScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _hoverClearScheduled = false;
      if (mounted) _clearHover();
    });
  }

  bool _trackHomeScroll(ScrollNotification notification) {
    if (notification.depth == 0) {
      if (notification is ScrollStartNotification) {
        _scrolling = true;
        _clearHoverAfterFrame();
      } else if (notification is ScrollEndNotification) {
        _scrolling = false;
      }
    }
    return false;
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
            final name = _fileName(entry.path);
            clips.add((
              path: entry.path,
              name: name,
              game: _samePath(root.path, parent) ? '' : _fileName(parent),
              modified: stat.modified,
              size: stat.size,
              event: _HighlightEvent.fromFilename(name),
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
    _clearHover();
    setState(() {
      _clips = clips;
      _visibleFolder = visibleFolder;
      _hasUnreadableFolders = hasUnreadableFolders;
      _initialScan = false;
    });
  }

  Future<void> _chooseFolder() async {
    _clearHover();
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
    final header = _buildHeader(context);
    final warning = _hasUnreadableFolders && _clips.isNotEmpty
        ? Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Text(
              l10n.highlightsUnreadableFolders,
              style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
            ),
          )
        : null;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final allowHover =
        widget.showGrid &&
        widget.enabled &&
        !_choosingFolder &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        !MediaQuery.disableAnimationsOf(context);
    if (_hoverAllowed && !allowHover) _clearHoverAfterFrame();
    _hoverAllowed = allowHover;

    if (widget.showGrid) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final inset = constraints.maxWidth >= 860 ? 16.0 : 12.0;
          final available = math.max(
            1.0,
            constraints.maxWidth - 2 * inset - _homeGridPadding.horizontal,
          );
          final referenceColumns = (available / _homeCardReferenceWidth)
              .floor()
              .clamp(1, 7);
          final referenceWidth =
              (available - (referenceColumns - 1) * _homeCardGap) /
              referenceColumns;
          final targetWidth = referenceWidth * _homeCardScale;
          final columns = math.max(
            1,
            ((available + _homeCardGap) / (targetWidth + _homeCardGap)).floor(),
          );
          final cardWidth = columns == 1
              ? math.min(available, _singleCardMaxWidth)
              : targetWidth;
          final gridWidth = columns * cardWidth + (columns - 1) * _homeCardGap;
          final sideInset = inset + math.max(0.0, (available - gridWidth) / 2);
          return NotificationListener<ScrollNotification>(
            onNotification: _trackHomeScroll,
            child: CustomScrollView(
              // Restore after scanning so the loading view cannot reset the offset.
              key: _initialScan
                  ? null
                  : PageStorageKey(('highlights-home', _customFolder)),
              clipBehavior: Clip.hardEdge,
              semanticChildCount: _clips.length,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: sideInset,
                    vertical: inset,
                  ),
                  sliver: SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(child: header),
                      if (widget.homeNotice case final notice?)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                          sliver: SliverToBoxAdapter(child: notice),
                        ),
                      if (warning != null) SliverToBoxAdapter(child: warning),
                      if (_clips.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _buildEmpty(context),
                        )
                      else
                        _buildClipSliver(
                          context,
                          constraints.maxWidth - 2 * sideInset,
                          columns: columns,
                          hover: _hover ??=
                              widget.createHoverPlayback?.call() ??
                              GalleryHoverPlayback(),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: theme.dividerColor, width: 0.5),
            ),
          ),
          child: header,
        ),
        ?warning,
        Expanded(
          child: _clips.isEmpty
              ? _buildEmpty(context)
              : LayoutBuilder(
                  builder: (context, constraints) => CustomScrollView(
                    semanticChildCount: _clips.length,
                    slivers: [_buildClipSliver(context, constraints.maxWidth)],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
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
    return Padding(
      padding: widget.showGrid
          ? const EdgeInsets.fromLTRB(16, 12, 12, 12)
          : const EdgeInsets.fromLTRB(12, 9, 8, 9),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pickVideo = widget.showGrid ? widget.onPickVideo : null;
          final openVideo = widget.enabled && pickVideo != null
              ? () {
                  _clearHover();
                  pickVideo();
                }
              : null;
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
                    onTap: openVideo,
                  )
                else
                  RippleIcon(
                    tooltip: l10n.openVideoTooltip,
                    size: 16,
                    padding: 6,
                    borderRadius: BorderRadius.circular(8),
                    onTap: openVideo,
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
    );
  }

  Widget _buildClipSliver(
    BuildContext context,
    double maxWidth, {
    int columns = 1,
    GalleryHoverPlayback? hover,
  }) {
    final textScaler = MediaQuery.textScalerOf(context);
    final titleHeight = (textScaler.scale(_clipNameSize) * _captionTextHeight)
        .ceilToDouble();
    final metadataHeight =
        (textScaler.scale(_clipMetadataSize) * _captionTextHeight)
            .ceilToDouble();
    final captionHeight =
        titleHeight + metadataHeight + _captionGap + _captionPadding.vertical;
    final padding = widget.showGrid
        ? _homeGridPadding
        : const EdgeInsets.all(10);
    final gap = widget.showGrid ? _homeCardGap : 9.0;
    final available = (maxWidth - padding.horizontal).clamp(
      1.0,
      double.infinity,
    );
    final width = (available - (columns - 1) * gap) / columns;
    final height = width / _coverAspectRatio + captionHeight;
    // Adjacent cards can both be animating, so each uses less than half a gap.
    final hoverScale = math.min(1.02, 1 + (gap - 2) / math.max(width, height));
    return SliverPadding(
      padding: padding,
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: gap,
          mainAxisSpacing: gap,
          mainAxisExtent: height,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => _buildClip(
            context,
            _clips[index],
            titleHeight: titleHeight,
            metadataHeight: metadataHeight,
            captionHeight: captionHeight,
            hoverScale: hoverScale,
            hover: hover,
            allowHover: _hoverAllowed,
          ),
          childCount: _clips.length,
          findChildIndexCallback: _clipIndex,
        ),
      ),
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
        child: Padding(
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
    required double captionHeight,
    required double hoverScale,
    required GalleryHoverPlayback? hover,
    required bool allowHover,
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
    final event = clip.event;
    final thumbnail = Stack(
      fit: StackFit.expand,
      children: [
        _buildCover(context, clip),
        if (hover != null && allowHover)
          ValueListenableBuilder<String?>(
            valueListenable: hover.visiblePath,
            builder: (context, playingPath, _) => playingPath == clip.path
                ? IgnorePointer(child: ClipRect(child: hover.buildVideo()))
                : const SizedBox.shrink(),
          ),
        if (event != null)
          PositionedDirectional(
            top: 8,
            end: 8,
            child: IgnorePointer(child: _HighlightEventBadge(event: event)),
          ),
      ],
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: thumbnail),
        Padding(padding: _captionPadding, child: caption),
      ],
    );
    final VoidCallback? open = widget.enabled
        ? () {
            _clearHover();
            widget.onOpen(clip.path);
          }
        : null;
    void trackScrubbing(bool active) {
      if (active) {
        _scrubbingPath = clip.path;
      } else if (_scrubbingPath == clip.path) {
        _scrubbingPath = null;
      }
    }

    final seekBar = hover == null
        ? null
        : ValueListenableBuilder<String?>(
            valueListenable: hover.visiblePath,
            builder: (context, playingPath, _) =>
                allowHover && playingPath == clip.path
                ? _PreviewScrubber(
                    path: clip.path,
                    playback: hover,
                    onScrubChanged: trackScrubbing,
                  )
                : const SizedBox.shrink(),
          );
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
                    hoverColor: Colors.transparent,
                  ),
                ),
              ),
              if (seekBar != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: captionHeight - _seekHitHeight / 2,
                  height: _seekHitHeight,
                  child: seekBar,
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
    final card = selection == null
        ? decorate(widget.selectedPath, content)
        : ValueListenableBuilder<String?>(
            valueListenable: selection,
            child: content,
            builder: (context, path, child) => decorate(path, child!),
          );
    bool startHover() {
      if (!_hoverAllowed ||
          _scrolling ||
          (_scrubbingPath != null && _scrubbingPath != clip.path)) {
        return false;
      }
      hover?.enter(clip.path);
      return true;
    }

    return KeyedSubtree(
      key: ValueKey(clip.path),
      child: hover == null
          ? card
          : _HoverHighlightCard(
              enabled: allowHover,
              scale: hoverScale,
              onHover: startHover,
              onExit: () => hover.leave(clip.path),
              isScrubbing: () => _scrubbingPath == clip.path,
              child: card,
            ),
    );
  }
}

class _HighlightEventBadge extends StatelessWidget {
  const _HighlightEventBadge({required this.event});

  final _HighlightEvent event;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    const ink = Color(0xFF171322);
    final isKill = event == _HighlightEvent.kill;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: isKill ? const Color(0xFFD5FF61) : const Color(0xFFFF8C99),
        shape: const BeveledRectangleBorder(
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(6),
            bottomLeft: Radius.circular(6),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isKill)
              const Icon(Icons.gps_fixed_rounded, size: 14, color: ink)
            else
              const CustomPaint(
                size: Size.square(14),
                painter: _SkullIcon(ink),
              ),
            const SizedBox(width: 5),
            Text(
              isKill ? l10n.highlightsKillBadge : l10n.highlightsDeathBadge,
              style: const TextStyle(
                color: ink,
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.4,
                height: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SkullIcon extends CustomPainter {
  const _SkullIcon(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 16, size.height / 16);
    final skull = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(8, 1)
      ..cubicTo(4.2, 1, 1.5, 3.6, 1.5, 7)
      ..cubicTo(1.5, 9.6, 3.2, 11.5, 5.2, 12)
      ..lineTo(5.2, 15)
      ..lineTo(10.8, 15)
      ..lineTo(10.8, 12)
      ..cubicTo(12.8, 11.5, 14.5, 9.6, 14.5, 7)
      ..cubicTo(14.5, 3.6, 11.8, 1, 8, 1)
      ..close()
      ..addOval(Rect.fromCircle(center: const Offset(5.2, 7.4), radius: 1.5))
      ..addOval(Rect.fromCircle(center: const Offset(10.8, 7.4), radius: 1.5))
      ..addRRect(
        RRect.fromRectXY(const Rect.fromLTWH(7.25, 10.25, 1.5, 2), 0.7, 0.7),
      );
    canvas.drawPath(skull, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SkullIcon oldDelegate) =>
      color != oldDelegate.color;
}

class _HoverHighlightCard extends StatefulWidget {
  const _HoverHighlightCard({
    required this.enabled,
    required this.scale,
    required this.onHover,
    required this.onExit,
    required this.isScrubbing,
    required this.child,
  });

  final bool enabled;
  final double scale;
  final bool Function() onHover;
  final VoidCallback onExit;
  final bool Function() isScrubbing;
  final Widget child;

  @override
  State<_HoverHighlightCard> createState() => _HoverHighlightCardState();
}

class _HoverHighlightCardState extends State<_HoverHighlightCard> {
  bool _hovering = false;
  bool _pointerInside = false;

  @override
  void didUpdateWidget(covariant _HoverHighlightCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _hovering = false;
  }

  void _hover() {
    _pointerInside = true;
    if (!widget.enabled || !widget.onHover()) return;
    if (!_hovering) setState(() => _hovering = true);
  }

  void _endHover() {
    if (_hovering) setState(() => _hovering = false);
    widget.onExit();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return MouseRegion(
      onEnter: (_) => _hover(),
      onHover: (_) => _hover(),
      onExit: (_) {
        _pointerInside = false;
        if (!widget.isScrubbing()) _endHover();
      },
      child: NotificationListener<_PreviewScrubEnded>(
        onNotification: (_) {
          if (!_pointerInside) {
            // Let the released seek reach the controller before leaving the card.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_pointerInside && !widget.isScrubbing()) {
                _endHover();
              }
            });
          }
          return true;
        },
        child: AnimatedScale(
          scale: _hovering && !reduceMotion ? widget.scale : 1,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          child: widget.child,
        ),
      ),
    );
  }
}

class _IdlePreviewTrack extends StatelessWidget {
  const _IdlePreviewTrack();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Center(
      child: SizedBox(
        width: double.infinity,
        height: 2,
        child: ColoredBox(
          color: Theme.of(context).accentColor.withValues(alpha: 0.30),
        ),
      ),
    ),
  );
}

class _PreviewScrubEnded extends Notification {}

class _PreviewScrubber extends StatefulWidget {
  const _PreviewScrubber({
    required this.path,
    required this.playback,
    required this.onScrubChanged,
  });

  final String path;
  final GalleryHoverPlayback playback;
  final ValueChanged<bool> onScrubChanged;

  @override
  State<_PreviewScrubber> createState() => _PreviewScrubberState();
}

class _PreviewScrubberState extends State<_PreviewScrubber> {
  double? _dragValue;
  bool _adjusting = false;

  @override
  void dispose() {
    if (_adjusting) widget.onScrubChanged(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    return ValueListenableBuilder(
      valueListenable: widget.playback.progress,
      builder: (context, progress, _) {
        final duration = progress.duration;
        final maximum = duration.inMicroseconds.toDouble();
        if (maximum <= 0) return const _IdlePreviewTrack();
        final value =
            (_dragValue ?? progress.position.inMicroseconds.toDouble()).clamp(
              0.0,
              maximum,
            );
        return SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2,
            trackShape: const RectangularSliderTrackShape(),
            activeTrackColor: theme.accentColor,
            inactiveTrackColor: theme.accentColor.withValues(alpha: 0.30),
            thumbColor: theme.accentColor,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
            overlayColor: theme.accentColor.withValues(alpha: 0.23),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Slider(
            padding: EdgeInsets.zero,
            value: value,
            max: maximum,
            label: l10n.highlightsPreviewPosition,
            semanticFormatterCallback: (value) => l10n.playbackPosition(
              timecode(
                Duration(microseconds: value.round()),
                showMilliseconds: false,
              ),
              timecode(duration, showMilliseconds: false),
            ),
            onChangeStart: (_) {
              _adjusting = true;
              widget.onScrubChanged(true);
            },
            onChanged: (value) => setState(() => _dragValue = value),
            onChangeEnd: (value) {
              _adjusting = false;
              widget.onScrubChanged(false);
              setState(() => _dragValue = null);
              widget.playback.seek(
                widget.path,
                Duration(microseconds: value.round()),
              );
              _PreviewScrubEnded().dispatch(context);
            },
          ),
        );
      },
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
