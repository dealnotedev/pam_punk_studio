import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderSliverGrid;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/preview_volume_control.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/timecode.dart';
import '../app/ui/video_recycle_drag.dart';
import '../app/ui/workspace_toolbar.dart';
import '../media/video_engine.dart';
import '../platform/windows/gameplay_recording_sources.dart';
import '../platform/windows/windows_explorer.dart';
import 'gallery_hover_playback.dart';
import 'gameplay_recording_library.dart';
import 'highlights_gallery_controller.dart';

class HighlightsGallery extends StatefulWidget {
  const HighlightsGallery({
    super.key,
    required this.onOpen,
    this.onRecycleClip,
    this.selectedPath,
    this.selection,
    this.initialFolder,
    this.onFolderChanged,
    this.loadCover,
    this.onPickVideo,
    this.homeNotice,
    this.enabled = true,
    this.controller,
    this.previewAudio,
    this.discoverSources,
    this.openFolder,
    this.createHoverPlayback,
  });

  static const videoExtensions = gameplayRecordingVideoExtensions;

  static bool accepts(String path) => acceptsGameplayRecordingVideo(path);

  final ValueChanged<String> onOpen;
  final Future<void> Function(
    String path,
    Future<void> Function() releasePreview, {
    String? replacementPath,
  })?
  onRecycleClip;
  final String? selectedPath;
  final ValueListenable<String?>? selection;
  final String? initialFolder;
  final ValueChanged<String>? onFolderChanged;
  final Future<File?> Function(String path)? loadCover;
  final VoidCallback? onPickVideo;
  final Widget? homeNotice;
  final bool enabled;
  final HighlightsGalleryController? controller;
  final GalleryPreviewAudio? previewAudio;
  @visibleForTesting
  final Future<List<GameplayRecordingSource>> Function()? discoverSources;
  @visibleForTesting
  final Future<void> Function(String path)? openFolder;
  @visibleForTesting
  final GalleryHoverPlayback Function()? createHoverPlayback;

  @override
  State<HighlightsGallery> createState() => _HighlightsGalleryState();
}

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
  static const _coverCacheSize = 64;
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
  static final _windowsUserPath = RegExp(
    r'^((?:\\\\\?\\)?[a-z]:[/\\]Users[/\\])([^/\\]+)',
    caseSensitive: false,
  );
  static const _sharedUserFolders = {
    'all users',
    'default',
    'default user',
    'public',
  };

  final _covers = <GameplayRecordingClip, Future<File?>>{};
  final _folderGrids = <String, GlobalKey>{};
  final _scrollController = ScrollController();
  Future<void> _coverQueue = Future<void>.value();
  ({String path, Future<File?> result})? _activeCover;
  late HighlightsGalleryController _controller;
  GameplayRecordingScan? _visibleScan;
  Set<String> _collapsedFolders = const {};
  ({bool visible, bool scanReady, double width, String? selection})?
  _lastLayout;
  double? _galleryScrollOffset;
  bool _selectionNeedsReveal = false;
  bool _choosingFolder = false;
  bool _visible = true;
  bool _routeIsCurrent = true;
  bool? _controllerActive;
  bool _hoverAllowed = false;
  bool _scrolling = false;
  bool _hoverClearScheduled = false;
  String? _recyclingPath;
  String? _adjustingPreviewPath;
  GalleryHoverPlayback? _hover;

  bool get _initialScan => _visibleScan == null;
  bool get _hasUnreadableFolders => _visibleScan?.hasUnreadableFolders ?? false;
  bool get _appResumed {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  Object get _folderExpansionStorageKey =>
      ('highlights-collapsed-folders', widget.initialFolder);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _attachController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restoreCollapsedFolders();
    _syncGalleryVisibility();
  }

  @override
  void didUpdateWidget(covariant HighlightsGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loadCover != widget.loadCover) _covers.clear();
    if (oldWidget.initialFolder != widget.initialFolder) {
      _restoreCollapsedFolders();
    }
    if (oldWidget.controller != widget.controller ||
        (widget.controller == null &&
            (oldWidget.initialFolder != widget.initialFolder ||
                oldWidget.discoverSources != widget.discoverSources))) {
      _detachController(oldWidget);
      _attachController();
      _syncGalleryVisibility();
    }
  }

  @override
  void dispose() {
    _detachController(widget);
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    _hover?.dispose();
    super.dispose();
  }

  void _restoreCollapsedFolders() {
    final bucket = PageStorage.maybeOf(context);
    if (bucket == null) return;
    _collapsedFolders =
        bucket.readState(context, identifier: _folderExpansionStorageKey)
            as Set<String>? ??
        const {};
  }

  void _toggleFolder(String path) {
    _clearHover();
    final collapsedFolders = {..._collapsedFolders};
    if (!collapsedFolders.remove(path)) collapsedFolders.add(path);
    setState(() => _collapsedFolders = collapsedFolders);
    PageStorage.maybeOf(context)?.writeState(
      context,
      collapsedFolders,
      identifier: _folderExpansionStorageKey,
    );
    _showLatestScanAfterFrame();
  }

  void _attachController() {
    _controller =
        widget.controller ??
        HighlightsGalleryController(
          library: RecordingLibrary(
            initialFolder: widget.initialFolder,
            discoverSources: widget.discoverSources,
            exportDirectory: VideoEngine.exportDirectory,
          ),
        );
    _replaceVisibleScan(_controller.value);
    _controller.addListener(_showLatestScan);
    _controllerActive = null;
  }

  void _detachController(HighlightsGallery previous) {
    _controller.removeListener(_showLatestScan);
    if (previous.controller == null) {
      _controller.dispose();
    } else {
      _controller.setActive(false);
    }
  }

  void _syncGalleryVisibility() {
    _visible = Visibility.of(context);
    _routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _updateControllerActivity();
  }

  void _updateControllerActivity() {
    final active = _visible && _routeIsCurrent && _appResumed;
    final previous = _controllerActive;
    if (active == previous) return;
    _controllerActive = active;
    _controller.setActive(active);
    if (previous == null) _controller.start();
  }

  void _showLatestScan() {
    var next = _controller.value;
    if (!_initialScan && (_scrolling || _belowTop)) {
      final recycledPath = _controller.publishingRecycledPath;
      if (recycledPath == null) return;
      next = _visibleScan!.withoutClip(recycledPath);
    }
    if (next == _visibleScan) return;
    _clearHover();
    setState(() => _replaceVisibleScan(next));
  }

  void _replaceVisibleScan(GameplayRecordingScan? scan) {
    _visibleScan = scan;
    final folders = {
      for (final folder in scan?.folders ?? const <GameplayRecordingFolder>[])
        folder.path,
    };
    _folderGrids.removeWhere((path, _) => !folders.contains(path));
  }

  void _showLatestScanAfterFrame() {
    if (_controller.value == _visibleScan) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showLatestScan();
    });
  }

  bool get _belowTop {
    final positions = _scrollController.positions;
    if (positions.length != 1) return false;
    final position = positions.single;
    return position.hasContentDimensions && position.extentBefore > 1;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _clearHover();
    _updateControllerActivity();
    setState(() {});
  }

  void _updateScrollForLayout(double width, {required bool visible}) {
    final selected = widget.selection;
    final selection = selected == null ? widget.selectedPath : selected.value;
    final layout = (
      visible: visible,
      scanReady: !_initialScan,
      width: width,
      selection: selection,
    );
    final previous = _lastLayout;
    if (previous == layout) return;
    _lastLayout = layout;

    if (selection != null &&
        previous?.selection == null &&
        _scrollController.hasClients) {
      _galleryScrollOffset = _scrollController.position.pixels;
    }
    if (selection == null) {
      _selectionNeedsReveal = false;
    } else if (previous?.selection != selection || previous?.width != width) {
      _selectionNeedsReveal = true;
    }
    final restoreOffset = selection == null ? _galleryScrollOffset : null;
    final reveal = layout.scanReady && _selectionNeedsReveal;
    if (!visible || (!reveal && restoreOffset == null)) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lastLayout != layout || !_scrollController.hasClients) {
        return;
      }
      final position = _scrollController.position;
      if (!position.hasContentDimensions) return;
      if (selection != null) {
        _selectionNeedsReveal = false;
        _revealSelection(position, selection);
      } else if (restoreOffset != null) {
        _galleryScrollOffset = null;
        _jumpWithinBounds(position, restoreOffset);
      }
    });
  }

  void _revealSelection(ScrollPosition position, String selection) {
    for (final folder
        in _visibleScan?.folders ?? const <GameplayRecordingFolder>[]) {
      final grid = _folderGrids[folder.path]?.currentContext
          ?.findRenderObject();
      if (grid is! RenderSliverGrid || grid.geometry == null) continue;
      final index = folder.clips.indexWhere(
        (clip) => _samePath(clip.path, selection),
      );
      if (index < 0) continue;
      // The selected card may be outside the lazy grid's built children.
      final row = grid.gridDelegate
          .getLayout(grid.constraints)
          .getGeometryForChildIndex(index);
      final viewport = RenderAbstractViewport.of(grid);
      final card = Rect.fromLTWH(
        0,
        row.scrollOffset,
        grid.constraints.crossAxisExtent,
        row.mainAxisExtent,
      );
      final top = viewport.getOffsetToReveal(grid, 0, rect: card).offset;
      final bottom = viewport.getOffsetToReveal(grid, 1, rect: card).offset;
      _jumpWithinBounds(
        position,
        position.pixels.clamp(math.min(top, bottom), top),
      );
      return;
    }
  }

  void _jumpWithinBounds(ScrollPosition position, double offset) {
    final target = offset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target != position.pixels) position.jumpTo(target);
  }

  void _clearHover() {
    _adjustingPreviewPath = null;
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

  bool _trackGalleryScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      _scrolling = true;
      _clearHoverAfterFrame();
    } else if (notification is ScrollEndNotification) {
      _scrolling = false;
      if (notification.metrics.extentBefore <= 1) _showLatestScanAfterFrame();
    }
    return false;
  }

  Future<void> _chooseFolder() async {
    _clearHover();
    setState(() => _choosingFolder = true);
    try {
      final folders = _visibleScan?.folders;
      final selected = await getDirectoryPath(
        initialDirectory: folders?.firstOrNull?.path,
      );
      if (!mounted || selected == null) return;
      await _controller.addFolder(selected);
      if (!mounted) return;
      widget.onFolderChanged?.call(selected);
    } catch (_) {
      if (!mounted) return;
      final l10n = context.l10n;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.highlightsAddFolderError)));
    } finally {
      if (mounted) setState(() => _choosingFolder = false);
    }
  }

  Future<void> _openRecordingFolder(String path) async {
    _clearHover();
    try {
      final openFolder = widget.openFolder;
      if (openFolder != null) {
        await openFolder(path);
      } else {
        await WindowsExplorer.openDirectory(
          Directory(path),
          createIfMissing: false,
        );
      }
    } catch (_) {
      if (!mounted) return;
      final message = context.l10n.highlightsOpenFolderError;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<File?>? _coverFor(GameplayRecordingClip clip) {
    final load = widget.loadCover;
    if (load == null) return null;

    final cached = _covers.remove(clip);
    if (cached != null) return _covers[clip] = cached;
    if (_recyclingPath == clip.path) return null;
    if (_covers.length >= _coverCacheSize) {
      _covers.remove(_covers.keys.first);
    }

    late final Future<File?> cover;
    cover = _coverQueue.then<File?>((_) async {
      if (!mounted || !identical(_covers[clip], cover)) return null;
      if (_recyclingPath == clip.path) {
        _covers.remove(clip);
        return null;
      }
      _activeCover = (path: clip.path, result: cover);
      try {
        return await load(clip.path);
      } catch (_) {
        return null;
      } finally {
        _activeCover = null;
      }
    });
    _coverQueue = cover.then<void>((_) {});
    return _covers[clip] = cover;
  }

  Future<void> _recycleClip(String path) async {
    final recycle = widget.onRecycleClip;
    if (recycle == null || _recyclingPath != null || !widget.enabled) return;
    _recyclingPath = path;
    final replacementPath = _replacementFor(path);
    try {
      await recycle(path, () async {
        _clearHover();
        final hover = _hover;
        final cover = _activeCover;
        await Future.wait<void>([
          if (hover != null) hover.releaseForRecycle(),
          if (cover != null && cover.path == path)
            cover.result.then<void>((_) {}),
        ]);
      }, replacementPath: replacementPath);
    } finally {
      if (mounted) setState(() => _recyclingPath = null);
    }
  }

  String? _replacementFor(String path) {
    String? previousPath;
    var found = false;
    for (final folder in _visibleScan?.folders ?? const []) {
      if (_collapsedFolders.contains(folder.path)) continue;
      for (final clip in folder.clips) {
        if (found) return clip.path;
        found = clip.path == path;
        if (!found) previousPath = clip.path;
      }
    }
    return found ? previousPath : null;
  }

  Widget _buildCover(BuildContext context, GameplayRecordingClip clip) {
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
    final l10n = context.l10n;
    final folders = _visibleScan?.folders ?? const <GameplayRecordingFolder>[];
    final clipCount = folders.fold(
      0,
      (count, folder) => _collapsedFolders.contains(folder.path)
          ? count
          : count + folder.clips.length,
    );
    final warning = _hasUnreadableFolders && folders.isNotEmpty
        ? Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Text(
              l10n.highlightsUnreadableFolders,
              style: TextStyle(fontSize: 12, color: theme.colorScheme.error),
            ),
          )
        : null;
    final allowHover =
        _visible &&
        widget.enabled &&
        !_choosingFolder &&
        _appResumed &&
        _routeIsCurrent &&
        !MediaQuery.disableAnimationsOf(context);
    if (_hoverAllowed && !allowHover) _clearHoverAfterFrame();
    _hoverAllowed = allowHover;

    final content = LayoutBuilder(
      builder: (context, constraints) {
        _updateScrollForLayout(constraints.maxWidth, visible: _visible);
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
          onNotification: _trackGalleryScroll,
          child: CustomScrollView(
            controller: _scrollController,
            // Restore after scanning so the loading view cannot reset the offset.
            key: _initialScan
                ? null
                : PageStorageKey(('highlights-home', widget.initialFolder)),
            clipBehavior: Clip.hardEdge,
            semanticChildCount: clipCount,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.symmetric(
                  horizontal: sideInset,
                  vertical: inset,
                ),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    if (widget.homeNotice case final notice?)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                        sliver: SliverToBoxAdapter(child: notice),
                      ),
                    if (warning != null) SliverToBoxAdapter(child: warning),
                    if (folders.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _buildEmpty(context),
                      )
                    else
                      ..._buildFolderSlivers(
                        context,
                        folders,
                        constraints.maxWidth - 2 * sideInset,
                        columns: columns,
                        hover: _hover ??=
                            widget.createHoverPlayback?.call() ??
                            GalleryHoverPlayback(audio: widget.previewAudio),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context),
        Expanded(child: content),
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return WorkspaceToolbar(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pickVideo = widget.onPickVideo;
          final openVideo = widget.enabled && pickVideo != null
              ? () {
                  _clearHover();
                  pickVideo();
                }
              : null;
          final labeledOpen =
              constraints.maxWidth >= 440 &&
              MediaQuery.textScalerOf(context).scale(12) <= 18;
          final compactTitle = constraints.maxWidth < 330;
          return Row(
            children: [
              Icon(
                Icons.video_library_outlined,
                size: 18,
                color: theme.colorScheme.secondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  label: compactTitle ? l10n.highlightsTitle : null,
                  excludeSemantics: compactTitle,
                  child: Text(
                    compactTitle
                        ? l10n.highlightsCompactTitle
                        : l10n.highlightsTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compactTitle ? 15 : 20,
                      fontWeight: FontWeight.w800,
                      color: theme.textColorPrimary,
                    ),
                  ),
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
                tooltip: l10n.highlightsAddFolder,
                size: 16,
                padding: 6,
                borderRadius: BorderRadius.circular(8),
                onTap: widget.enabled && !_initialScan && !_choosingFolder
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
                onTap: _initialScan
                    ? null
                    : () => unawaited(_controller.refresh(discover: true)),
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

  List<Widget> _buildFolderSlivers(
    BuildContext context,
    List<GameplayRecordingFolder> folders,
    double maxWidth, {
    required int columns,
    required GalleryHoverPlayback hover,
  }) {
    var clipOffset = 0;
    final slivers = <Widget>[];
    for (final folder in folders) {
      final expanded = !_collapsedFolders.contains(folder.path);
      slivers.add(
        SliverMainAxisGroup(
          key: ValueKey(folder.path),
          slivers: [
            SliverToBoxAdapter(
              child: _buildFolderHeader(context, folder, expanded: expanded),
            ),
            if (expanded)
              _buildClipSliver(
                context,
                folder.clips,
                maxWidth,
                key: _folderGrids.putIfAbsent(folder.path, GlobalKey.new),
                columns: columns,
                hover: hover,
                clipOffset: clipOffset,
              ),
          ],
        ),
      );
      if (expanded) clipOffset += folder.clips.length;
    }
    return slivers;
  }

  Widget _buildFolderHeader(
    BuildContext context,
    GameplayRecordingFolder folder, {
    required bool expanded,
  }) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final sources = folder.kinds
        .map(
          (kind) => switch (kind) {
            GameplayRecordingSourceKind.nvidiaHighlights => 'NVIDIA Highlights',
            GameplayRecordingSourceKind.nvidiaGallery =>
              l10n.highlightsNvidiaGallery,
            GameplayRecordingSourceKind.obs => 'OBS Studio',
            GameplayRecordingSourceKind.xboxGameBar => 'Xbox Game Bar',
            GameplayRecordingSourceKind.amdReLive => 'AMD Radeon ReLive',
            GameplayRecordingSourceKind.outplayed => 'Outplayed',
            GameplayRecordingSourceKind.medal => 'Medal',
            GameplayRecordingSourceKind.geforceNow => 'GeForce NOW',
            GameplayRecordingSourceKind.custom => null,
          },
        )
        .nonNulls
        .join(' · ');
    final pathSpan = _folderPathSpan(
      folder.path,
      l10n.highlightsPathUser,
      theme,
    );
    final displayPath = pathSpan.toPlainText();
    final name = _fileName(displayPath);
    final title = sources.isNotEmpty
        ? sources
        : (name.isEmpty ? displayPath : name);
    final action = widget.openFolder != null || Platform.isWindows
        ? () => unawaited(_openRecordingFolder(folder.path))
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showLabel =
              constraints.maxWidth >= 420 &&
              MediaQuery.textScalerOf(context).scale(12) <= 18;
          return Row(
            children: [
              Semantics(
                label: expanded
                    ? l10n.highlightsCollapseSection
                    : l10n.highlightsExpandSection,
                expanded: expanded,
                child: RippleIcon(
                  size: 19,
                  padding: 9,
                  borderRadius: BorderRadius.circular(7),
                  background: theme.surfaceTertiary,
                  onTap: () => _toggleFolder(folder.path),
                  iconWidget: Icon(
                    expanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    size: 19,
                    color: theme.textColorPrimary,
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
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: theme.textColorPrimary,
                        ),
                      ),
                    ),
                    Text.rich(
                      pathSpan,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.textColorSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (showLabel)
                CustomButton(
                  text: l10n.highlightsOpenFolder,
                  style: CustomButtonStyle.secondary,
                  prefixIcon: Icons.folder_open_outlined,
                  onTap: action,
                )
              else
                RippleIcon(
                  tooltip: l10n.highlightsOpenFolder,
                  size: 16,
                  padding: 6,
                  borderRadius: BorderRadius.circular(8),
                  onTap: action,
                  iconWidget: Icon(
                    Icons.folder_open_outlined,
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

  TextSpan _folderPathSpan(String path, String userLabel, ThemeData theme) {
    final profile = _windowsUserPath.firstMatch(path);
    if (profile == null ||
        _sharedUserFolders.contains(profile[2]!.toLowerCase())) {
      return TextSpan(text: path);
    }
    return TextSpan(
      text: profile[1],
      children: [
        TextSpan(
          text: '[$userLabel]',
          style: TextStyle(
            color: theme.accentColor,
            backgroundColor: theme.accentSubtle,
            fontWeight: FontWeight.w600,
          ),
        ),
        TextSpan(text: path.substring(profile.end)),
      ],
    );
  }

  Widget _buildClipSliver(
    BuildContext context,
    List<GameplayRecordingClip> clips,
    double maxWidth, {
    required GlobalKey key,
    required int columns,
    required int clipOffset,
    required GalleryHoverPlayback hover,
  }) {
    final textScaler = MediaQuery.textScalerOf(context);
    final titleHeight = (textScaler.scale(_clipNameSize) * _captionTextHeight)
        .ceilToDouble();
    final metadataHeight =
        (textScaler.scale(_clipMetadataSize) * _captionTextHeight)
            .ceilToDouble();
    final captionHeight =
        titleHeight + metadataHeight + _captionGap + _captionPadding.vertical;
    final available = (maxWidth - _homeGridPadding.horizontal).clamp(
      1.0,
      double.infinity,
    );
    final width = (available - (columns - 1) * _homeCardGap) / columns;
    final height = width / _coverAspectRatio + captionHeight;
    // Adjacent cards can both be animating, so each uses less than half a gap.
    final hoverScale = math.min(
      1.02,
      1 + (_homeCardGap - 2) / math.max(width, height),
    );
    return SliverPadding(
      padding: _homeGridPadding,
      sliver: SliverGrid(
        key: key,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: _homeCardGap,
          mainAxisSpacing: _homeCardGap,
          mainAxisExtent: height,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => _buildClip(
            context,
            clips[index],
            titleHeight: titleHeight,
            metadataHeight: metadataHeight,
            captionHeight: captionHeight,
            hoverScale: hoverScale,
            hover: hover,
            allowHover: _hoverAllowed,
          ),
          childCount: clips.length,
          semanticIndexOffset: clipOffset,
          findChildIndexCallback: (key) {
            if (key is! ValueKey<String>) return null;
            final index = clips.indexWhere((clip) => clip.path == key.value);
            return index < 0 ? null : index;
          },
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    if (_initialScan) {
      return Center(
        child: SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: theme.accentColor,
            semanticsLabel: l10n.highlightsFindingFolders,
          ),
        ),
      );
    }
    final message = _hasUnreadableFolders
        ? l10n.highlightsUnreadableFolders
        : l10n.highlightsAddFolderHint;
    final color = _hasUnreadableFolders
        ? theme.colorScheme.error
        : theme.textColorSecondary;
    final icon = _hasUnreadableFolders
        ? Icons.warning_amber_rounded
        : Icons.video_library_outlined;
    final style = TextStyle(fontSize: 13, color: color);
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
            const SizedBox(height: 14),
            CustomButton(
              text: l10n.highlightsAddFolder,
              style: CustomButtonStyle.secondary,
              prefixIcon: Icons.folder_open_outlined,
              onTap: widget.enabled && !_choosingFolder ? _chooseFolder : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClip(
    BuildContext context,
    GameplayRecordingClip clip, {
    required double titleHeight,
    required double metadataHeight,
    required double captionHeight,
    required double hoverScale,
    required GalleryHoverPlayback hover,
    required bool allowHover,
  }) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatShortDate(clip.modified);
    final time = TimeOfDay.fromDateTime(clip.modified).format(context);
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
    final event = _HighlightEvent.fromFilename(clip.name);
    final canRecycle = widget.enabled && widget.onRecycleClip != null;
    final cover = _buildCover(context, clip);
    final thumbnail = Stack(
      fit: StackFit.expand,
      children: [
        cover,
        if (allowHover)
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
    void trackPreviewAdjustment(bool active) {
      if (active) {
        _adjustingPreviewPath = clip.path;
      } else if (_adjustingPreviewPath == clip.path) {
        _adjustingPreviewPath = null;
      }
    }

    final tapSurface = Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: radius,
        onTap: open,
        mouseCursor: canRecycle ? SystemMouseCursors.grab : null,
        canRequestFocus: widget.enabled,
        excludeFromSemantics: true,
        focusColor: theme.colorScheme.secondary.withValues(alpha: 0.23),
        hoverColor: Colors.transparent,
      ),
    );
    Widget decorate(String? path, Widget child, Listenable pointerActivity) {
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
                child: canRecycle
                    ? VideoRecycleSource(
                        key: ValueKey(clip.path),
                        name: clip.name,
                        thumbnailBottomInset: captionHeight,
                        preview: cover,
                        onDragStart: _clearHover,
                        onRecycle: () => _recycleClip(clip.path),
                        child: tapSurface,
                      )
                    : tapSurface,
              ),
              if (allowHover)
                Positioned.fill(
                  child: ValueListenableBuilder<String?>(
                    valueListenable: hover.visiblePath,
                    builder: (context, playingPath, _) =>
                        playingPath != clip.path
                        ? const SizedBox.shrink()
                        : Stack(
                            children: [
                              PositionedDirectional(
                                top: 8,
                                start: 8,
                                child: _GalleryPreviewVolume(
                                  audio: hover.audio,
                                  pointerActivity: pointerActivity,
                                  onAdjustmentChanged: trackPreviewAdjustment,
                                ),
                              ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: captionHeight - _seekHitHeight / 2,
                                height: _seekHitHeight,
                                child: _PreviewScrubber(
                                  path: clip.path,
                                  playback: hover,
                                  onScrubChanged: trackPreviewAdjustment,
                                ),
                              ),
                            ],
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

    Widget buildCard(Listenable pointerActivity) {
      final selection = widget.selection;
      return selection == null
          ? decorate(widget.selectedPath, content, pointerActivity)
          : ValueListenableBuilder<String?>(
              valueListenable: selection,
              child: content,
              builder: (context, path, child) =>
                  decorate(path, child!, pointerActivity),
            );
    }

    bool startHover() {
      if (!_hoverAllowed ||
          _recyclingPath != null ||
          _scrolling ||
          (_adjustingPreviewPath != null &&
              _adjustingPreviewPath != clip.path)) {
        return false;
      }
      hover.enter(clip.path);
      return true;
    }

    return KeyedSubtree(
      key: ValueKey(clip.path),
      child: _HoverHighlightCard(
        enabled: allowHover,
        scale: hoverScale,
        onHover: startHover,
        onExit: () => hover.leave(clip.path),
        isAdjustingPreview: () => _adjustingPreviewPath == clip.path,
        builder: buildCard,
      ),
    );
  }
}

class _HighlightEventBadge extends StatelessWidget {
  const _HighlightEventBadge({required this.event});

  final _HighlightEvent event;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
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
    required this.isAdjustingPreview,
    required this.builder,
  });

  final bool enabled;
  final double scale;
  final bool Function() onHover;
  final VoidCallback onExit;
  final bool Function() isAdjustingPreview;
  final Widget Function(Listenable pointerActivity) builder;

  @override
  State<_HoverHighlightCard> createState() => _HoverHighlightCardState();
}

class _HoverHighlightCardState extends State<_HoverHighlightCard> {
  final _pointerActivity = ValueNotifier(0);
  bool _hovering = false;
  bool _pointerInside = false;

  @override
  void didUpdateWidget(covariant _HoverHighlightCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _hovering = false;
  }

  @override
  void dispose() {
    _pointerActivity.dispose();
    super.dispose();
  }

  void _hover() {
    _pointerInside = true;
    if (!widget.enabled || !widget.onHover()) return;
    _pointerActivity.value++;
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
        if (!widget.isAdjustingPreview()) _endHover();
      },
      child: NotificationListener<_PreviewAdjustmentEnded>(
        onNotification: (_) {
          if (!_pointerInside) {
            // Let the slider apply its final value before leaving the card.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_pointerInside && !widget.isAdjustingPreview()) {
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
          child: widget.builder(_pointerActivity),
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

class _PreviewAdjustmentEnded extends Notification {}

class _GalleryPreviewVolume extends StatefulWidget {
  const _GalleryPreviewVolume({
    required this.audio,
    required this.pointerActivity,
    required this.onAdjustmentChanged,
  });

  final GalleryPreviewAudio audio;
  final Listenable pointerActivity;
  final ValueChanged<bool> onAdjustmentChanged;

  @override
  State<_GalleryPreviewVolume> createState() => _GalleryPreviewVolumeState();
}

class _GalleryPreviewVolumeState extends State<_GalleryPreviewVolume> {
  static const _hideDelay = Duration(seconds: 2);

  Timer? _hideTimer;
  bool _visible = true;
  bool _adjusting = false;

  @override
  void initState() {
    super.initState();
    widget.pointerActivity.addListener(_showTemporarily);
    _showTemporarily();
  }

  @override
  void dispose() {
    widget.pointerActivity.removeListener(_showTemporarily);
    _hideTimer?.cancel();
    if (_adjusting) widget.onAdjustmentChanged(false);
    super.dispose();
  }

  void _showTemporarily() {
    _hideTimer?.cancel();
    if (!_visible) setState(() => _visible = true);
    if (!_adjusting) {
      _hideTimer = Timer(_hideDelay, () => setState(() => _visible = false));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    return ValueListenableBuilder<double>(
      valueListenable: widget.audio,
      builder: (context, volume, _) => PreviewVolumeControl(
        value: volume,
        showTooltips: false,
        onChanged: widget.audio.setVolume,
        onToggleMute: widget.audio.toggleMute,
        onChangeStart: (_) {
          _adjusting = true;
          _hideTimer?.cancel();
          widget.onAdjustmentChanged(true);
        },
        onChangeEnd: (_) {
          _adjusting = false;
          _showTemporarily();
          widget.onAdjustmentChanged(false);
          _PreviewAdjustmentEnded().dispatch(context);
        },
        background: const Color(0xDC15132D),
        foreground: const Color(0xFFF5F4FF),
      ),
    );
  }
}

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
    final l10n = context.l10n;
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
              _PreviewAdjustmentEnded().dispatch(context);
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
