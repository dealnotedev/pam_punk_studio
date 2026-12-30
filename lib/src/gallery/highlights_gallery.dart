import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderSliverGrid;
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/buttons.dart';
import '../app/ui/clip_tag_chip.dart';
import '../app/ui/preview_seek_bar.dart';
import '../app/ui/preview_volume_control.dart';
import '../app/ui/ripple_icon.dart';
import '../app/ui/themes.dart';
import '../app/ui/video_recycle_drag.dart';
import '../app/ui/workspace_toolbar.dart';
import '../catalog/clip_file_key.dart';
import '../catalog/clip_rating_store.dart';
import '../catalog/project_summary.dart';
import '../export/encoding_plan.dart' show AudioFormat;
import '../media/video_engine.dart';
import '../platform/windows/gameplay_recording_sources.dart';
import '../platform/windows/windows_explorer.dart';
import 'clip_cover_badge.dart';
import 'clip_rating_badge.dart';
import 'clip_tag_filter_bar.dart';
import 'clip_tag_search.dart';
import 'export_recording_card.dart';
import 'gallery_hover_playback.dart';
import 'gallery_section_header.dart';
import 'gallery_tag_filter.dart';
import 'gameplay_recording_library.dart';
import 'grouped_recording_grid.dart';
import 'highlight_event.dart';
import 'highlights_gallery_controller.dart';
import 'library_history.dart';
import 'library_layout.dart';
import 'library_section.dart';
import 'library_sidebar.dart';
import 'missing_clips_section.dart';
import 'rated_clip_sort_toggle.dart';
import 'recording_card_frame.dart';
import 'recording_card_menu.dart';
import 'recording_groups.dart';
import 'recording_move.dart';

class HighlightsGallery extends StatefulWidget {
  const HighlightsGallery({
    super.key,
    required this.onOpen,
    this.onEditClipTags,
    this.onSetViewed,
    this.probe,
    this.onRecycleClip,
    this.onMoveClip,
    this.selectedPath,
    this.loadCover,
    this.ratings,
    this.projects,
    this.catalogClipPaths,
    this.tags,
    this.missingClips,
    this.onLocateMissingClip,
    this.onSearchMissingClip,
    this.onRemoveMissingClip,
    this.onSearchMissingClips,
    this.onRemoveMissingClips,
    this.busyMissingClipKey,
    this.onPickVideo,
    this.homeNotice,
    this.enabled = true,
    required this.controller,
    this.history,
    this.onSendExportToPhone,
    this.onExportPreviewStart,
    this.previewAudio,
    this.openFolder,
    this.createHoverPlayback,
    this.missingCoverCacheDirectory,
  });

  final ValueChanged<String> onOpen;
  final ValueChanged<GameplayRecordingClip>? onEditClipTags;
  final void Function(GameplayRecordingClip clip, bool viewed)? onSetViewed;
  final Future<VideoInfo> Function(String path)? probe;
  final Future<void> Function(
    String path,
    Future<void> Function() releasePreview, {
    String? replacementPath,
  })?
  onRecycleClip;
  final Future<RecordingLocation?> Function(
    RecordingLocation source,
    String destinationFolder,
    Future<void> Function() releasePreview,
  )?
  onMoveClip;
  final String? selectedPath;
  final Future<HighlightCover?> Function(
    String path, {
    required bool includeMetadata,
  })?
  loadCover;
  final ValueListenable<Map<ClipFileKey, int>>? ratings;
  final ValueListenable<Map<ClipFileKey, ProjectSummary>>? projects;

  /// Supplies original paths from the same snapshot as [ratings] and [tags].
  final Map<ClipFileKey, String> Function()? catalogClipPaths;

  final ValueListenable<Map<ClipFileKey, List<String>>>? tags;
  final ValueListenable<List<CatalogClip>>? missingClips;
  final ValueChanged<CatalogClip>? onLocateMissingClip;
  final Future<bool> Function(CatalogClip)? onSearchMissingClip;
  final ValueChanged<CatalogClip>? onRemoveMissingClip;
  final ValueChanged<List<CatalogClip>>? onSearchMissingClips;
  final ValueChanged<List<CatalogClip>>? onRemoveMissingClips;
  final ClipFileKey? busyMissingClipKey;
  final VoidCallback? onPickVideo;
  final Widget? homeNotice;
  final bool enabled;
  final HighlightsGalleryController controller;
  final LibraryHistory? history;
  final SendSavedExport? onSendExportToPhone;
  final VoidCallback? onExportPreviewStart;
  final GalleryPreviewAudio? previewAudio;
  @visibleForTesting
  final Directory? missingCoverCacheDirectory;
  @visibleForTesting
  final Future<void> Function(String path)? openFolder;
  @visibleForTesting
  final GalleryHoverPlayback Function()? createHoverPlayback;

  @override
  State<HighlightsGallery> createState() => _HighlightsGalleryState();
}

class _HighlightsGalleryState extends State<HighlightsGallery>
    with WidgetsBindingObserver {
  static const _coverCacheSize = 64;
  static const _homeCardGap = 28.0;
  static const _homeGridPadding = EdgeInsets.fromLTRB(
    14,
    GallerySectionHeader.gridTop,
    14,
    14,
  );
  static const _minColumnWidth = 275.0;
  static const _preferredColumnWidth = 440.0;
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

  final _covers = <(GameplayRecordingClip, bool), Future<HighlightCover?>>{};
  final _libraryGrid = GlobalKey();
  final _filter = GalleryTagFilter();
  final _searchFocus = FocusNode(debugLabel: 'Search tags');
  ShortcutRegistryEntry? _searchShortcut;
  ({double position, double? home})? _beforeFilter;
  final _scrollController = ScrollController();
  Future<void> _coverQueue = Future<void>.value();
  ({String path, Future<HighlightCover?> result})? _activeCover;
  HighlightsGalleryController get _controller => widget.controller;
  GameplayRecordingScan? _visibleScan;
  Set<String> _collapsedFolders = const {};
  List<GameplayRecordingClip> _ratedClips = const [];
  List<GameplayRecordingClip> _projectClips = const [];
  Map<ClipFileKey, ProjectSummary> get _projects =>
      widget.projects?.value ?? const {};
  LibrarySection _selected = LibrarySection.all;
  LibrarySection get _section =>
      _filter.active ? LibrarySection.search : _selected;
  bool get _inEditor => widget.selectedPath != null;
  late RecordingGroups _recordings;
  List<GameplayRecordingClip> _unseen = const [];
  List<List<GameplayRecordingClip>> _newDates = const [];
  List<GameplayRecordingClip> get _exports =>
      widget.history?.exports.value ?? const [];
  // Membership lasts for one visit, including opens from Ctrl+O or another window.
  final _newVisit = <ClipFileKey>{};
  int _unseenCount = 0;
  late Listenable _catalogUpdates;
  int _catalogRevision = 0;
  Map<ClipFileKey, GameplayRecordingClip> _available = const {};
  RatedClipSort _ratedSort = RatedClipSort.highestRated;
  ({bool visible, bool scanReady, String? selection})? _lastLayout;
  double? _galleryScrollOffset;
  bool _choosingFolder = false;
  bool _visible = true;
  bool _routeIsCurrent = true;
  bool? _controllerActive;
  bool _hoverAllowed = false;
  bool _scrolling = false;
  bool _hoverClearScheduled = false;
  String? _movingPath;
  String? _adjustingPreviewPath;
  GalleryHoverPlayback? _hover;

  bool get _initialScan => _visibleScan == null;
  bool get _hasUnreadableFolders => _visibleScan?.hasUnreadableFolders ?? false;
  bool get _appResumed {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  static const _folderExpansionStorageKey = 'highlights-collapsed-folders';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _attachController();
    _listenToCatalog();
    widget.history?.addListener(_historyChanged);
    widget.history?.exports.addListener(_exportsChanged);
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
    if (widget.history != oldWidget.history) {
      oldWidget.history?.removeListener(_historyChanged);
      oldWidget.history?.exports.removeListener(_exportsChanged);
      widget.history?.addListener(_historyChanged);
      widget.history?.exports.addListener(_exportsChanged);
      _newVisit.clear();
      _loadViewed();
      _updateUnseen();
    }
    if (oldWidget.loadCover != widget.loadCover) _covers.clear();
    if (oldWidget.ratings != widget.ratings ||
        oldWidget.projects != widget.projects ||
        oldWidget.tags != widget.tags ||
        oldWidget.missingClips != widget.missingClips ||
        oldWidget.catalogClipPaths != widget.catalogClipPaths) {
      _catalogUpdates.removeListener(_onCatalogChanged);
      _listenToCatalog();
      if (widget.tags == null) _filter.clear();
      _updateCatalogClips();
    }
    if ((oldWidget.selectedPath == null) != (widget.selectedPath == null)) {
      _clearHoverAfterFrame();
    }
    if (oldWidget.controller != widget.controller) {
      _detachController(oldWidget.controller);
      _attachController();
      _syncGalleryVisibility();
    }
  }

  @override
  void dispose() {
    widget.history?.removeListener(_historyChanged);
    widget.history?.exports.removeListener(_exportsChanged);
    _catalogUpdates.removeListener(_onCatalogChanged);
    _searchShortcut?.dispose();
    _searchFocus.dispose();
    _detachController(_controller);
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

  void _toggleTag(String tag) => _changeFilter(() => _filter.toggle(tag));

  void _changeMatchMode(bool all) {
    if (all == _filter.matchAll) return;
    _changeFilter(() => _filter.setMatchAll(all));
  }

  void _changeFilter(VoidCallback change) {
    _clearHover();
    if (!_filter.active) {
      _beforeFilter = (
        position: _scrollController.hasClients ? _scrollController.offset : 0.0,
        home: _galleryScrollOffset,
      );
    }
    setState(() {
      final wasNew = _section == LibrarySection.unseen;
      change();
      if (wasNew != (_section == LibrarySection.unseen)) {
        _updateUnseen();
      }
    });
    final previous = _beforeFilter!;
    final selection = _lastLayout?.selection;
    final restoring = !_filter.active;
    if (restoring) _beforeFilter = null;
    // Home and the editor pane share a controller but have different grids.
    final home = previous.home ?? previous.position;
    if (selection != null) _galleryScrollOffset = restoring ? home : 0.0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (restoring && selection != null) {
        _jumpWithinBounds(position, previous.position);
        _revealSelection(position, selection);
      } else {
        _jumpWithinBounds(position, restoring ? home : 0.0);
      }
      _showLatestScan();
    });
  }

  void _attachController() {
    _replaceVisibleScan(_controller.value);
    _controller.addListener(_showLatestScan);
    _controllerActive = null;
  }

  void _detachController(HighlightsGalleryController controller) {
    controller.removeListener(_showLatestScan);
    controller.setActive(false);
  }

  void _syncGalleryVisibility() {
    _visible = Visibility.of(context);
    _routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _searchShortcut ??= ShortcutRegistry.maybeOf(context)?.addAll({
      const SingleActivator(LogicalKeyboardKey.keyF, control: true):
          VoidCallbackIntent(_focusTagSearch),
    });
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

  void _showLatestScan({bool force = false}) {
    var next = _controller.value;
    final recycledPath = _controller.publishingRecycledPath;
    if (!force &&
        !_initialScan &&
        _section != LibrarySection.unseen &&
        (_scrolling || _belowTop) &&
        !_hasNewManualSource(next)) {
      next = switch ((_controller.publishingRemovedFolderPath, recycledPath)) {
        (final folder?, _) => _visibleScan!.withoutFolder(folder),
        (_, final clip?) => _visibleScan!.withoutClip(clip),
        _ => _visibleScan,
      };
    }
    if (next == _visibleScan && recycledPath == null) return;
    _clearHover();
    setState(() => _replaceVisibleScan(next, recycledPath: recycledPath));
  }

  // Defer background arrivals while scrolling, but show sources the user
  // explicitly added from Missing clips without requiring a scroll to the top.
  bool _hasNewManualSource(GameplayRecordingScan? next) {
    if (next == null || _section != LibrarySection.all) return false;
    final current = {for (final folder in _visibleScan!.folders) folder.path};
    return next.folders.any(
      (folder) =>
          folder.kinds.contains(GameplayRecordingSourceKind.custom) &&
          !current.contains(folder.path),
    );
  }

  void _replaceVisibleScan(
    GameplayRecordingScan? scan, {
    String? recycledPath,
  }) {
    _visibleScan = scan;
    _recordings = RecordingGroups(
      scan?.folders.expand((folder) => folder.clips) ?? const [],
    );
    _newVisit.removeWhere((key) => !_recordings.byFile.containsKey(key));
    _loadViewed();
    _updateUnseen();
    _updateCatalogClips(recycledPath: recycledPath);
  }

  void _listenToCatalog() {
    _catalogUpdates = Listenable.merge([
      widget.ratings,
      widget.projects,
      widget.tags,
      widget.missingClips,
    ])..addListener(_onCatalogChanged);
  }

  bool get _showingCatalogClips =>
      _filter.active ||
      _section == LibrarySection.rated ||
      _section == LibrarySection.projects;

  void _onCatalogChanged() {
    if (_showingCatalogClips) _clearHover();
    setState(_updateCatalogClips);
  }

  void _updateCatalogClips({String? recycledPath}) {
    final revision = ++_catalogRevision;
    final scores = widget.ratings?.value ?? const <ClipFileKey, int>{};
    final tags = widget.tags?.value ?? const <ClipFileKey, List<String>>{};
    final projects = _projects;
    if (scores.isEmpty && widget.tags == null && projects.isEmpty) {
      _applyCatalogClips(const {});
      return;
    }

    final paths = {
      for (final entry in projects.entries) entry.key: entry.value.path,
      ...?widget.catalogClipPaths?.call(),
    };
    final missing = {
      for (final clip in widget.missingClips?.value ?? const <CatalogClip>[])
        clip.key,
    };
    final scanned = <ClipFileKey, GameplayRecordingClip>{};
    final scannedPaths = <String>{};
    for (final MapEntry(key: key, value: clip) in _recordings.byFile.entries) {
      if (_samePath(clip.path, recycledPath)) continue;
      if (missing.contains(key)) continue;
      // Untagged also includes files that have never been opened or rated.
      if (widget.tags != null ||
          scores.containsKey(key) ||
          projects.containsKey(key)) {
        scanned[key] = clip;
      }
      if (paths.isNotEmpty) scannedPaths.add(key.pathKey);
    }

    final detached = {
      for (final entry in paths.entries)
        if (!scannedPaths.contains(entry.key.pathKey) &&
            !missing.contains(entry.key) &&
            (scores.containsKey(entry.key) ||
                tags.containsKey(entry.key) ||
                projects.containsKey(entry.key)) &&
            !_samePath(entry.value, recycledPath))
          entry.key: entry.value,
    };
    if (detached.isEmpty) {
      _applyCatalogClips(scanned);
      return;
    }
    // Keep previously visible clips in place while rechecking files on disk.
    _applyCatalogClips({
      ...scanned,
      for (final key in detached.keys) key: ?_available[key],
    });
    unawaited(_checkDetachedClips(revision, scanned, detached));
  }

  void _applyCatalogClips(Map<ClipFileKey, GameplayRecordingClip> available) {
    _available = available;
    _ratedClips = _sortRatedClips();
    _projectClips = _sortProjectClips();
    final tags = widget.tags;
    if (tags != null) _filter.update(available, tags.value);
  }

  void _exportsChanged() => setState(() {});

  void _historyChanged() {
    setState(_updateUnseen);
  }

  void _loadViewed() {
    if (_initialScan) return;
    unawaited(widget.history?.loadViewed(_recordings.byFile.keys));
  }

  void _updateUnseen() {
    final unseen = _recordings.byFile.keys.where(
      (key) => widget.history?.isUnseen(key) ?? true,
    );
    if (_section != LibrarySection.unseen) {
      _unseenCount = unseen.length;
      _newVisit.clear();
      _unseen = const [];
      _newDates = const [];
      return;
    }
    final arrivals = unseen.toList();
    _unseenCount = arrivals.length;
    _newVisit.addAll(arrivals);
    _unseen = _recordings.byCreation(_newVisit);
    _newDates = groupRecordingDates(_unseen);
  }

  void _selectSection(LibrarySection section) {
    if (!widget.enabled || section == _section) return;
    _clearHover();
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _showLatestScan(force: true);
    setState(() {
      _selected = section;
      _beforeFilter = null;
      _filter.clear();
      _updateUnseen();
    });
    if (section == LibrarySection.exports) {
      unawaited(widget.history?.refreshExports());
    }
  }

  List<List<GameplayRecordingClip>>? get _sectionGroups => switch (_section) {
    LibrarySection.all => _recordings.dates,
    LibrarySection.unseen => _newDates,
    LibrarySection.sessions => _recordings.sessions,
    _ => null,
  };

  List<GameplayRecordingClip> get _sectionClips => switch (_section) {
    LibrarySection.all => _recordings.all,
    LibrarySection.search => _filter.results,
    LibrarySection.unseen => _unseen,
    LibrarySection.rated => _ratedClips,
    LibrarySection.sessions => _recordings.sessionOrder,
    LibrarySection.projects => _projectClips,
    LibrarySection.exports => _exports,
    LibrarySection.sources =>
      (_visibleScan?.folders ?? const <GameplayRecordingFolder>[])
          .where((folder) => !_collapsedFolders.contains(folder.path))
          .expand((folder) => folder.clips)
          .toList(),
  };

  Future<void> _checkDetachedClips(
    int revision,
    Map<ClipFileKey, GameplayRecordingClip> scanned,
    Map<ClipFileKey, String> paths,
  ) async {
    final clips = await Future.wait([
      for (final MapEntry(key: key, value: path) in paths.entries)
        _readCatalogClip(key, path),
    ]);
    if (!mounted || revision != _catalogRevision) return;
    for (final clip in clips.nonNulls) {
      final key = clip.fileKey;
      scanned[key] = _available[key] ?? clip;
    }
    if (mapEquals(scanned, _available)) return;
    if (_showingCatalogClips) _clearHover();
    setState(() => _applyCatalogClips(scanned));
  }

  static Future<GameplayRecordingClip?> _readCatalogClip(
    ClipFileKey key,
    String path,
  ) async {
    try {
      final clip = await readGameplayRecordingClip(File(path));
      if (clip != null && clip.fileKey == key) {
        return clip;
      }
    } on FileSystemException {
      // The original file may be offline.
    }
    return null;
  }

  List<GameplayRecordingClip> _sortProjectClips() {
    final projects = [
      for (final entry in _projects.entries)
        if (_available[entry.key] case final clip?)
          (clip: clip, updated: entry.value.updatedAtUs),
    ];
    projects.sort((a, b) {
      final order = b.updated.compareTo(a.updated);
      return order != 0 ? order : compareRecordingsNewestFirst(a.clip, b.clip);
    });
    return [for (final project in projects) project.clip];
  }

  List<GameplayRecordingClip> _sortRatedClips() {
    final scores = widget.ratings?.value;
    final rated = [
      for (final entry in _available.entries)
        if (scores?[entry.key] case final rating?)
          (clip: entry.value, rating: rating),
    ];
    rated.sort((a, b) {
      final order = switch (_ratedSort) {
        RatedClipSort.highestRated => b.rating.compareTo(a.rating),
        RatedClipSort.newest => b.clip.modified.compareTo(a.clip.modified),
        RatedClipSort.oldest => a.clip.modified.compareTo(b.clip.modified),
        RatedClipSort.name => a.clip.name.toLowerCase().compareTo(
          b.clip.name.toLowerCase(),
        ),
      };
      if (order != 0) return order;
      return compareRecordingsNewestFirst(a.clip, b.clip);
    });
    return [for (final entry in rated) entry.clip];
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
    setState(() {
      if (state == AppLifecycleState.resumed) _updateCatalogClips();
    });
  }

  void _updateScrollForLayout() {
    final selection = widget.selectedPath;
    final layout = (
      visible: _visible,
      scanReady: !_initialScan,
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
    if (!_visible || !layout.scanReady) return;
    final restoreOffset = _galleryScrollOffset;
    if (selection == null && restoreOffset == null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lastLayout != layout || !_scrollController.hasClients) {
        return;
      }
      final position = _scrollController.position;
      if (!position.hasContentDimensions) return;
      if (selection != null) {
        _revealSelection(position, selection);
      } else if (restoreOffset != null) {
        _galleryScrollOffset = null;
        _jumpWithinBounds(position, restoreOffset);
      }
    });
  }

  // The editor queue has one clip per row and a heading before each group.
  int _queueRowFor(String selection) {
    bool matches(GameplayRecordingClip clip) => _samePath(clip.path, selection);
    final groups = _sectionGroups;
    if (groups == null) return _sectionClips.indexWhere(matches);
    var row = 0;
    for (final group in groups) {
      final index = group.indexWhere(matches);
      if (index >= 0) return row + 1 + index;
      row += 1 + group.length;
    }
    return -1;
  }

  void _revealSelection(ScrollPosition position, String selection) {
    final grid = _libraryGrid.currentContext?.findRenderObject();
    if (grid is! RenderSliverGrid || grid.geometry == null) return;
    final rowIndex = _queueRowFor(selection);
    if (rowIndex < 0) return;
    final row = grid.gridDelegate
        .getLayout(grid.constraints)
        .getGeometryForChildIndex(rowIndex);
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

  GalleryHoverPlayback get _hoverPlayback => _hover ??=
      widget.createHoverPlayback?.call() ??
      GalleryHoverPlayback(audio: widget.previewAudio);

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
      final controller = _controller;
      await controller.addFolder(selected);
      if (!mounted || controller != _controller) return;
      _showLatestScan(force: true);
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

  Future<void> _removeFolder(String path) async {
    _clearHover();
    final controller = _controller;
    final RecordingFolderRemoval? removal;
    try {
      removal = await controller.removeFolder(path);
    } catch (_) {
      if (!mounted || controller != _controller) return;
      final message = context.l10n.highlightsRemoveFolderError;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    final removedFolder = removal;
    if (!mounted || controller != _controller || removedFolder == null) return;

    final l10n = context.l10n;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.highlightsFolderRemoved),
        duration: const Duration(seconds: 5),
        persist: false,
        action: SnackBarAction(
          label: l10n.highlightsUndoRemoveFolder,
          onPressed: () => unawaited(_restoreFolder(controller, removedFolder)),
        ),
      ),
    );
  }

  Future<void> _restoreFolder(
    HighlightsGalleryController controller,
    RecordingFolderRemoval removal,
  ) async {
    if (!mounted || controller != _controller) return;
    try {
      await controller.restoreFolder(removal);
      if (mounted && controller == _controller) _showLatestScan(force: true);
    } catch (_) {
      if (!mounted || controller != _controller) return;
      final message = context.l10n.highlightsRestoreFolderError;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _refreshGallery() async {
    unawaited(widget.history?.refresh());
    await _controller.refreshFromUser();
    if (!mounted) return;
    _showLatestScan(force: true);
    _onCatalogChanged();
  }

  Future<HighlightCover?>? _coverFor(
    GameplayRecordingClip clip, {
    bool includeMetadata = false,
  }) {
    final load = widget.loadCover;
    if (load == null) return null;

    final key = (clip, includeMetadata);
    final cached = _covers.remove(key);
    if (cached != null) return _covers[key] = cached;
    if (_movingPath == clip.path) return null;
    if (_covers.length >= _coverCacheSize) {
      _covers.remove(_covers.keys.first);
    }

    late final Future<HighlightCover?> cover;
    cover = _coverQueue.then<HighlightCover?>((_) async {
      if (!mounted || !identical(_covers[key], cover)) return null;
      if (_movingPath == clip.path) {
        _covers.remove(key);
        return null;
      }
      _activeCover = (path: clip.path, result: cover);
      try {
        return await load(clip.path, includeMetadata: includeMetadata);
      } catch (_) {
        return null;
      } finally {
        _activeCover = null;
      }
    });
    _coverQueue = cover.then<void>((_) {});
    return _covers[key] = cover;
  }

  Future<File?>? _cachedMissingCover(CatalogClip clip) {
    Future<File?>? inMemory;
    for (final entry in _covers.entries) {
      final (source, _) = entry.key;
      if (source.fileKey == clip.key) {
        inMemory = entry.value.then((cover) => cover?.image);
        break;
      }
    }
    final createdAtUs = clip.createdAtUs;
    if (createdAtUs == null) return inMemory;

    Future<File?> loadFromDisk() => VideoEngine.cachedHighlightCover(
      clip.path,
      sizeBytes: clip.key.sizeBytes,
      modifiedAtUs: clip.key.modifiedAtUs,
      createdAtUs: createdAtUs,
      cacheDirectory: widget.missingCoverCacheDirectory,
    );

    return inMemory?.then<File?>((cover) => cover ?? loadFromDisk()) ??
        loadFromDisk();
  }

  Future<void> _recycleClip(String path) async {
    final recycle = widget.onRecycleClip;
    if (recycle == null || _movingPath != null || !widget.enabled) return;
    _movingPath = path;
    final replacementPath = _section == LibrarySection.exports
        ? null
        : _replacementFor(path);
    try {
      await recycle(
        path,
        () => _releasePreview(path),
        replacementPath: replacementPath,
      );
    } finally {
      if (mounted) setState(() => _movingPath = null);
    }
  }

  Future<void> _releasePreview(String path) async {
    _clearHover();
    final hover = _hover;
    final cover = _activeCover;
    await Future.wait<void>([
      if (hover != null) hover.releaseForRecycle(),
      if (cover != null && cover.path == path) cover.result.then<void>((_) {}),
    ]);
  }

  // Resolve the current Sources list once at pickup, not for every gallery card.
  Iterable<VideoMoveDestination> _destinations(String path) sync* {
    if (widget.onMoveClip == null) return;
    final folders = _controller.value?.folders;
    if (folders == null) return;
    final current = File(path).parent.uri.normalizePath().toFilePath();
    final targets = <VideoMoveDestination>[];
    for (final folder in folders) {
      final candidate = Directory(folder.path).uri.normalizePath().toFilePath();
      if (_samePath(candidate, current)) continue;
      final label = _folderLabel(context, folder);
      targets.add(
        VideoMoveDestination(
          name: label.name,
          path: folder.path,
          displayPath: label.path.toPlainText(),
        ),
      );
    }
    targets.sort((a, b) {
      final order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return order != 0 ? order : a.path.compareTo(b.path);
    });
    yield* targets;
  }

  Future<void> _moveClip(
    RecordingLocation source,
    VideoMoveDestination folder, {
    bool undo = false,
  }) async {
    final move = widget.onMoveClip;
    if (move == null || _movingPath != null || !widget.enabled) return;
    if (!undo &&
        _controller.value?.folders.any((f) => f.path == folder.path) != true) {
      _showLatestScan(force: true);
      return;
    }
    _movingPath = source.path;
    final inNewVisit = _newVisit.contains(source.key);
    try {
      final moved = await move(
        source,
        folder.path,
        () => _releasePreview(source.path),
      );
      if (!mounted || moved == null) return;
      _showLatestScan(force: true);
      if (inNewVisit &&
          _section == LibrarySection.unseen &&
          _newVisit.add(moved.key)) {
        _updateUnseen();
      }
      final l10n = context.l10n;
      final original = File(source.path).parent.path;
      final previous = _folderPathSpan(
        original,
        l10n.highlightsPathUser,
        Theme.of(context),
      ).toPlainText();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(l10n.videoMoved(_fileName(source.path), folder.name)),
            persist: false,
            action: undo
                ? null
                : SnackBarAction(
                    label: l10n.videoMoveUndo,
                    onPressed: () {
                      if (!mounted) return;
                      unawaited(
                        _moveClip(
                          moved,
                          VideoMoveDestination(name: previous, path: original),
                          undo: true,
                        ),
                      );
                    },
                  ),
          ),
        );
    } finally {
      if (mounted) setState(() => _movingPath = null);
    }
  }

  String? _replacementFor(String path) {
    final clips = _sectionClips;
    final index = clips.indexWhere((clip) => _samePath(clip.path, path));
    if (index < 0 || clips.length < 2) return null;
    return clips[index + 1 < clips.length ? index + 1 : index - 1].path;
  }

  Widget _coverImage(
    BuildContext context,
    File? cover, {
    PunkGlyph fallback = PunkGlyph.movie,
  }) {
    final theme = Theme.of(context);
    final placeholder = Center(
      child: PunkIcon(fallback, size: 28, color: theme.textColorSecondary),
    );
    return ColoredBox(
      color: theme.galleryCoverSurface,
      child: cover == null
          ? placeholder
          : Image.file(
              cover,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              errorBuilder: (context, error, stackTrace) => placeholder,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final folders = _visibleScan?.folders ?? const <GameplayRecordingFolder>[];
    final queue = _inEditor;
    final counts = {
      LibrarySection.all: _recordings.byFile.length,
      LibrarySection.unseen: _unseenCount,
      LibrarySection.rated: _ratedClips.length,
      LibrarySection.sessions: _recordings.sessions.length,
      LibrarySection.projects: _projectClips.length,
      LibrarySection.exports: _exports.length,
      LibrarySection.sources: folders.length,
    };
    final clipCount = switch (_section) {
      LibrarySection.search => _filter.results.length,
      LibrarySection.unseen => _unseen.length,
      LibrarySection.sessions => _recordings.byFile.length,
      LibrarySection.sources => folders.fold<int>(
        0,
        (count, folder) => _collapsedFolders.contains(folder.path)
            ? count
            : count + folder.clips.length,
      ),
      _ => counts[_section]!,
    };
    final warning =
        _hasUnreadableFolders &&
            folders.isNotEmpty &&
            _section != LibrarySection.exports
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

    _updateScrollForLayout();
    final content = LayoutBuilder(
      builder: (context, constraints) {
        final inset = queue
            ? 0.0
            : constraints.maxWidth >= 860
            ? 16.0
            : 12.0;
        return NotificationListener<ScrollNotification>(
          onNotification: _trackGalleryScroll,
          child: CustomScrollView(
            controller: _scrollController,
            // Restore after scanning so the loading view cannot reset the offset.
            key: _initialScan ? null : const PageStorageKey('highlights-home'),
            clipBehavior: Clip.hardEdge,
            semanticChildCount: clipCount,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.all(inset),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    if (widget.homeNotice case final notice? when !queue)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                        sliver: SliverToBoxAdapter(child: notice),
                      ),
                    if (!queue && warning != null)
                      SliverToBoxAdapter(child: warning),
                    if (widget.missingClips case final missingClips?)
                      MissingClipsSection(
                        key: const ValueKey('missing-clips'),
                        clips: !queue && _section == LibrarySection.all
                            ? missingClips.value
                            : const [],
                        projects: _projects,
                        cachedCover: _cachedMissingCover,
                        enabled: widget.enabled,
                        onSearchSelected: widget.onSearchMissingClips,
                        onRemoveSelected: widget.onRemoveMissingClips,
                        onLocate: widget.enabled
                            ? widget.onLocateMissingClip
                            : null,
                        onSearch: widget.enabled
                            ? widget.onSearchMissingClip
                            : null,
                        onRemove: widget.enabled
                            ? widget.onRemoveMissingClip
                            : null,
                        busyClipKey: widget.busyMissingClipKey,
                      ),
                    if (_filter.active)
                      SliverToBoxAdapter(child: _buildFilterBar()),
                    ..._buildSectionSlivers(
                      context,
                      folders,
                      width: constraints.maxWidth - 2 * inset,
                      clipCount: clipCount,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context, clipCount),
        Expanded(child: PunkScrollView(child: content)),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = LibraryLayout.forWidth(constraints.maxWidth);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!queue)
              SizedBox(
                width: layout.paneWidth,
                child: FocusTraversalGroup(
                  child: LibrarySidebar(
                    selected: _section,
                    counts: counts,
                    onSelected: _selectSection,
                    compact: layout == LibraryLayout.compact,
                    storagePath: widget.history?.exportDirectory.path,
                  ),
                ),
              ),
            Expanded(child: body),
          ],
        );
      },
    );
  }

  List<Widget> _buildSectionSlivers(
    BuildContext context,
    List<GameplayRecordingFolder> folders, {
    required double width,
    required int clipCount,
  }) {
    final gridWidth = math.max(1.0, width - _cardPadding.horizontal);
    final capacity = (gridWidth / _minColumnWidth).floor().clamp(1, 7);
    final columns = _inEditor
        ? 1
        : (gridWidth / _preferredColumnWidth).ceil().clamp(1, capacity);
    // Collapsed and empty folders still have a header.
    if (!_inEditor &&
        _section == LibrarySection.sources &&
        folders.isNotEmpty) {
      return _buildFolderSlivers(context, folders, width, columns: columns);
    }
    if (clipCount == 0) {
      return [
        if (!_inEditor || _filter.active || _section == LibrarySection.projects)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _filter.active
                ? _buildNoTagMatches(context)
                : _buildSectionEmpty(context),
          ),
      ];
    }
    if (_section == LibrarySection.exports) return [_buildExports(gridWidth)];
    return [
      if (!_inEditor && _section == LibrarySection.rated)
        SliverToBoxAdapter(
          child: Padding(
            padding: GallerySectionHeader.padding.copyWith(top: 4),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: RatedClipSortToggle(
                value: _ratedSort,
                onChanged: widget.enabled ? _changeRatedSort : null,
              ),
            ),
          ),
        ),
      _buildClipSliver(context, _sectionClips, gridWidth, columns: columns),
    ];
  }

  Widget _buildSectionEmpty(BuildContext context) {
    final l10n = context.l10n;
    final message = switch (_section) {
      LibrarySection.unseen when _recordings.byFile.isNotEmpty =>
        l10n.libraryNoNew,
      LibrarySection.projects => l10n.libraryNoProjects,
      LibrarySection.exports => l10n.libraryNoExports,
      LibrarySection.rated => l10n.libraryNoRated,
      _ => null,
    };
    if (message == null) return _buildEmpty(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).textColorSecondary),
        ),
      ),
    );
  }

  Widget _buildExports(double width) {
    final files = _exports;
    final canRecycle = widget.enabled && widget.onRecycleClip != null;
    final hoverScale = _cardHoverScale(width);
    Widget item(BuildContext context, int index) {
      final clip = files[index];
      final audio = AudioFormat.fromPath(clip.path) != null;
      final row = FutureBuilder<HighlightCover?>(
        key: ValueKey(clip),
        future: audio ? null : _coverFor(clip, includeMetadata: true),
        builder: (context, snapshot) => ExportRecordingCard(
          clip: clip,
          cover: _coverImage(
            context,
            snapshot.data?.image,
            fallback: audio ? PunkGlyph.musicNote : PunkGlyph.movie,
          ),
          video: snapshot.data?.video,
          probe: widget.probe,
          enabled: widget.enabled,
          onPreviewStart: widget.onExportPreviewStart,
          onRecycle: canRecycle ? () => _recycleClip(clip.path) : null,
          destinations: _destinations(clip.path),
          onMove: widget.onMoveClip == null
              ? null
              : (folder) =>
                    _moveClip((path: clip.path, key: clip.fileKey), folder),
          onSendToPhone: widget.onSendExportToPhone,
        ),
      );
      return _HoverHighlightCard(
        key: ValueKey(clip.path),
        enabled: _hoverAllowed,
        scale: hoverScale,
        onHover: () => !_scrolling && _movingPath == null,
        builder: (_) => row,
      );
    }

    return SliverPadding(
      padding: _cardPadding,
      sliver: SliverList.separated(
        itemCount: files.length,
        itemBuilder: item,
        separatorBuilder: (_, _) => Gap(_cardGap),
      ),
    );
  }

  void _focusTagSearch() {
    if (!_searchFocus.hasFocus &&
        _visible &&
        _routeIsCurrent &&
        widget.enabled &&
        widget.tags != null) {
      _clearHover();
      _searchFocus.requestFocus();
    }
  }

  void _clearTagFilters() => _changeFilter(_filter.clear);

  Widget _buildFilterBar() => ClipTagFilterBar(
    tags: _filter.tags,
    untagged: _filter.untagged,
    onSearch: widget.enabled ? _focusTagSearch : null,
    clipCount: _filter.results.length,
    matchAll: _filter.matchAll,
    onMatchAllChanged: widget.enabled ? _changeMatchMode : null,
    onClear: widget.enabled ? _clearTagFilters : null,
  );

  ClipTagSearch _buildSearch({required bool compact, Widget? anchor}) =>
      ClipTagSearch(
        compact: compact,
        anchor: anchor,
        focusNode: _searchFocus,
        suggestions: _filter.suggestions,
        selectedKeys: _filter.selectedKeys,
        untagged: _filter.untagged,
        untaggedCount: _filter.untaggedCount,
        onClear: widget.enabled && _filter.active ? _clearTagFilters : null,
        onToggleUntagged: widget.enabled
            ? () => _changeFilter(_filter.toggleUntagged)
            : null,
        onToggle: widget.enabled ? _toggleTag : null,
      );

  Widget _buildHeader(BuildContext context, int clipCount) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    if (_inEditor) {
      final title = Semantics(
        header: true,
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                heightFactor: 1,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _section.label(context),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: theme.textColorPrimary,
                    ),
                  ),
                ),
              ),
            ),
            if (!_initialScan) ...[
              const Gap(8),
              PunkSurface(
                depth: PunkDepth.inset,
                radius: 10,
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                child: Text(
                  '$clipCount',
                  style: TextStyle(
                    color: theme.textColorSecondary,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
      return WorkspaceToolbar(
        child: widget.tags == null
            ? title
            : _buildSearch(compact: true, anchor: title),
      );
    }
    final exports = _section == LibrarySection.exports;
    final VoidCallback? folderAction;
    if (!widget.enabled || _initialScan || _choosingFolder) {
      folderAction = null;
    } else if (exports) {
      folderAction = _exports.isEmpty
          ? null
          : () => _openRecordingFolder(widget.history!.exportDirectory.path);
    } else {
      folderAction = _chooseFolder;
    }
    return WorkspaceToolbar(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pickVideo = exports ? null : widget.onPickVideo;
          final openVideo = widget.enabled && pickVideo != null
              ? () {
                  _clearHover();
                  pickVideo();
                }
              : null;
          final scale = MediaQuery.textScalerOf(context).scale(12);
          final compactSearch = constraints.maxWidth < 560 || scale > 15;
          final labeledOpen =
              constraints.maxWidth >= (widget.tags == null ? 440 : 720) &&
              scale <= 18;
          final wideHome = constraints.maxWidth >= 600;
          return Padding(
            padding: EdgeInsets.symmetric(
              vertical: wideHome && MediaQuery.sizeOf(context).height >= 700
                  ? 18
                  : 0,
            ),
            child: Row(
              children: [
                if (wideHome) const Gap(14),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            _section.label(context),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: wideHome ? 28 : 20,
                              fontWeight: FontWeight.w800,
                              color: theme.textColorPrimary,
                            ),
                          ),
                        ),
                        if (wideHome &&
                            !_initialScan &&
                            _section != LibrarySection.sources &&
                            _section != LibrarySection.sessions &&
                            scale <= 15) ...[
                          const Gap(10),
                          Text(
                            '$clipCount',
                            style: TextStyle(
                              fontSize: 14,
                              color: theme.textColorSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (widget.tags != null) ...[
                  SizedBox(
                    width: compactSearch
                        ? null
                        : (constraints.maxWidth * .32).clamp(200.0, 325.0),
                    child: _buildSearch(compact: compactSearch),
                  ),
                  Gap(compactSearch ? 7 : 18),
                ],
                if (pickVideo != null) ...[
                  if (labeledOpen)
                    SizedBox(
                      width: 150,
                      child: CustomButton(
                        text: l10n.openVideo,
                        tooltip: l10n.openVideoTooltip,
                        style: CustomButtonStyle.primary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        prefixIcon: PunkGlyph.openVideo,
                        onTap: openVideo,
                      ),
                    )
                  else
                    RippleIcon(
                      tooltip: l10n.openVideoTooltip,
                      size: 16,
                      padding: 6,
                      borderRadius: BorderRadius.circular(8),
                      background: theme.buttonColorPrimary,
                      onTap: openVideo,
                      iconWidget: PunkIcon(
                        PunkGlyph.openVideo,
                        size: 16,
                        color: theme.buttonTextColorPrimary,
                      ),
                    ),
                  Gap(wideHome ? 14 : 5),
                ],
                if (_section == LibrarySection.sources &&
                    constraints.maxWidth >= 900 &&
                    scale <= 15 &&
                    _visibleScan?.folders.isNotEmpty == true) ...[
                  CustomButton(
                    text: l10n.highlightsAddFolder,
                    prefixIcon: PunkGlyph.folderOpen,
                    style: CustomButtonStyle.secondary,
                    onTap: folderAction,
                  ),
                  const Gap(5),
                ] else
                  RippleIcon(
                    tooltip: exports
                        ? l10n.libraryOpenExports
                        : l10n.highlightsAddFolder,
                    size: 16,
                    padding: 6,
                    borderRadius: BorderRadius.circular(8),
                    onTap: folderAction,
                    disabledReason: exports && _exports.isEmpty
                        ? l10n.libraryNoExports
                        : null,
                    iconWidget: PunkIcon(
                      PunkGlyph.folderOpen,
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
                      : () => unawaited(_refreshGallery()),
                  iconWidget: PunkIcon(
                    PunkGlyph.refresh,
                    size: 16,
                    color: theme.textColorPrimary,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _changeRatedSort(RatedClipSort sort) {
    if (_ratedSort == sort) return;
    _clearHover();
    setState(() {
      _ratedSort = sort;
      _ratedClips = _sortRatedClips();
    });
  }

  List<Widget> _buildFolderSlivers(
    BuildContext context,
    List<GameplayRecordingFolder> folders,
    double maxWidth, {
    required int columns,
  }) {
    final compactFolderButton =
        maxWidth - GallerySectionHeader.padding.horizontal < 420 ||
        MediaQuery.textScalerOf(context).scale(12) > 18;
    var clipOffset = 0;
    final slivers = <Widget>[];
    for (final folder in folders) {
      final expanded = !_collapsedFolders.contains(folder.path);
      slivers.add(
        SliverMainAxisGroup(
          key: ValueKey(folder.path),
          slivers: [
            SliverToBoxAdapter(
              child: _buildFolderHeader(
                context,
                folder,
                expanded: expanded,
                compactButton: compactFolderButton,
              ),
            ),
            if (expanded)
              _buildClipSliver(
                context,
                folder.clips,
                math.max(1.0, maxWidth - _cardPadding.horizontal),
                columns: columns,
                clipOffset: clipOffset,
              ),
          ],
        ),
      );
      if (expanded) clipOffset += folder.clips.length;
    }
    return slivers;
  }

  ({String name, TextSpan path}) _folderLabel(
    BuildContext context,
    GameplayRecordingFolder folder,
  ) {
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
    return (name: title, path: pathSpan);
  }

  Widget _buildFolderHeader(
    BuildContext context,
    GameplayRecordingFolder folder, {
    required bool expanded,
    required bool compactButton,
  }) {
    final l10n = context.l10n;
    final label = _folderLabel(context, folder);
    final action = widget.openFolder != null || Platform.isWindows
        ? () => unawaited(_openRecordingFolder(folder.path))
        : null;
    final count = folder.clips.length;
    return GallerySectionHeader.collapsible(
      expanded: expanded,
      onToggle: () => _toggleFolder(folder.path),
      title: Text(label.name),
      subtitle: Text.rich(label.path),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: l10n.highlightsOpenFolder,
            child: CustomButton(
              text: compactButton
                  ? count.toString()
                  : l10n.highlightsFolderVideoCount(count),
              style: CustomButtonStyle.secondary,
              prefixIcon: compactButton ? null : PunkGlyph.folderOpen,
              onTap: action,
            ),
          ),
          const Gap(6),
          Semantics(
            label: l10n.highlightsRemoveFolder,
            child: CustomButton(
              text: '',
              style: CustomButtonStyle.secondary,
              prefixIcon: PunkGlyph.close,
              padding: const EdgeInsets.all(7),
              onTap: widget.enabled
                  ? () => unawaited(_removeFolder(folder.path))
                  : null,
            ),
          ),
        ],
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

  EdgeInsets get _cardPadding {
    if (!_inEditor) return _homeGridPadding;
    return EdgeInsets.fromLTRB(
      WorkspaceToolbar.startPadding,
      _filter.active ? GallerySectionHeader.gridTop : 8,
      WorkspaceToolbar.startPadding,
      8,
    );
  }

  double get _cardGap => _inEditor ? 18 : _homeCardGap;

  // Neighboring cards can animate together, so each uses less than half a gap.
  double _cardHoverScale(double longestSide) =>
      math.min(1.02, 1 + (_cardGap - 2) / longestSide);

  Widget _buildClipSliver(
    BuildContext context,
    List<GameplayRecordingClip> clips,
    double available, {
    required int columns,
    int clipOffset = 0,
  }) {
    final layout = RecordingCardLayout(
      width: (available - (columns - 1) * _cardGap) / columns,
      textScaler: MediaQuery.textScalerOf(context),
      inEditor: _inEditor,
    );
    final height = layout.height;
    final hoverScale = _cardHoverScale(math.max(layout.width, height));
    Widget card(
      BuildContext context,
      GameplayRecordingClip clip, {
      bool gameInHeading = false,
    }) => _buildClip(
      context,
      clip,
      layout,
      hoverScale,
      gameInHeading: gameInHeading,
    );
    if (_sectionGroups case final groups?) {
      return GroupedRecordingGrid(
        gridKey: _libraryGrid,
        contentWidth: available,
        narrow: _inEditor,
        groups: groups,
        section: _section,
        columns: columns,
        gap: _cardGap,
        padding: _cardPadding,
        rowHeight: height,
        buildCard: card,
      );
    }
    return SliverPadding(
      padding: _cardPadding,
      sliver: SliverGrid(
        key: _inEditor ? _libraryGrid : null,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: _cardGap,
          mainAxisSpacing: _cardGap,
          mainAxisExtent: height,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => card(context, clips[index]),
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

  Widget _buildNoTagMatches(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final canBroaden = _filter.matchAll && _filter.tags.length > 1;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          PunkIcon(
            _filter.untagged ? PunkGlyph.untagged : PunkGlyph.search,
            size: 24,
            color: theme.accentColor,
          ),
          Text(
            _filter.untagged ? l10n.clipTagNoUntagged : l10n.clipTagNoClips,
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.textColorPrimary),
          ),
          if (canBroaden)
            CustomButton(
              style: CustomButtonStyle.secondary,
              text: l10n.clipTagMatchAny,
              onTap: widget.enabled ? () => _changeMatchMode(false) : null,
            ),
        ],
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
          child: PunkActivityIndicator(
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
        ? PunkGlyph.warning
        : PunkGlyph.videoLibrary;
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
            const Gap(12),
            Text(
              l10n.highlightsEmpty,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: theme.textColorPrimary,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            const Gap(6),
            Text(message, textAlign: TextAlign.center, style: style),
            if (widget.onPickVideo != null) ...[
              const Gap(4),
              Text(
                l10n.highlightsDropVideoHint,
                textAlign: TextAlign.center,
                style: style,
              ),
            ],
            const Gap(14),
            CustomButton(
              text: l10n.highlightsAddFolder,
              style: CustomButtonStyle.secondary,
              prefixIcon: PunkGlyph.folderOpen,
              onTap: widget.enabled && !_choosingFolder ? _chooseFolder : null,
            ),
          ],
        ),
      ),
    );
  }

  ({String label, String inline}) _clipSubtitle(
    BuildContext context,
    GameplayRecordingClip clip,
    ProjectSummary? project, {
    required bool gameInHeading,
  }) {
    final l10n = context.l10n;
    final localizations = MaterialLocalizations.of(context);
    if (project != null) {
      final edited = DateTime.fromMicrosecondsSinceEpoch(project.updatedAtUs);
      final metadata = l10n.libraryProjectMetadata(
        l10n.editLayerCount(project.layerCount),
        localizations.formatShortDate(edited),
      );
      return (label: metadata, inline: metadata);
    }
    final stamp = (_section.usesCreationDate ? clip.created : clip.modified)
        .toLocal();
    final date = localizations.formatShortDate(stamp);
    final time = TimeOfDay.fromDateTime(stamp).format(context);
    final recordedAt = l10n.highlightsRecordedAt(date, time);
    final source = _section == LibrarySection.search
        ? _fileName(
            _folderPathSpan(
              File(clip.path).parent.path,
              l10n.highlightsPathUser,
              Theme.of(context),
            ).toPlainText(),
          )
        : clip.game;
    final label = source.isEmpty
        ? recordedAt
        : l10n.highlightsClipMetadata(source, recordedAt);
    final inline = gameInHeading || source.isEmpty
        ? time
        : l10n.highlightsClipMetadata(source, time);
    return (label: label, inline: inline);
  }

  Widget _buildClip(
    BuildContext context,
    GameplayRecordingClip clip,
    RecordingCardLayout layout,
    double hoverScale, {
    required bool gameInHeading,
  }) {
    final theme = Theme.of(context);
    final coverInset = layout.coverInset;
    final captionHeight = layout.captionHeight;
    final captionPadding = layout.captionPadding;
    final l10n = context.l10n;
    final hover = _hoverPlayback;
    final allowHover = _hoverAllowed;
    final key = clip.fileKey;
    final project = _section == LibrarySection.projects ? _projects[key] : null;
    final subtitle = _clipSubtitle(
      context,
      clip,
      project,
      gameInHeading: gameInHeading,
    );
    final tags = widget.tags?.value[key] ?? const <String>[];
    // Date and session headings already show the recording date. Other
    // sections keep a full row for project, folder and recording metadata.
    final tagsBelow =
        _sectionGroups != null &&
        layout.inlineTags &&
        tags.isNotEmpty &&
        tags.length <= 2;
    final metadata = Text(
      tagsBelow ? subtitle.inline : subtitle.label,
      semanticsLabel: subtitle.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: RecordingCardLayout.metadataSize,
        color: theme.textColorSecondary,
      ),
    );
    final inLibrary = _recordings.byFile.containsKey(key);
    final isNew = inLibrary && (widget.history?.isUnseen(key) ?? true);
    final caption = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: layout.titleHeight,
          child: Row(
            children: [
              if (isNew) ...[
                Semantics(
                  label: l10n.libraryNewBadge,
                  excludeSemantics: true,
                  child: ClipCoverBadge(
                    label: l10n.libraryNewBadge.toUpperCase(),
                    background: theme.accentSubtle,
                    foreground: theme.accentColor,
                  ),
                ),
                const Gap(6),
              ],
              Expanded(
                child: Text(
                  clip.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: layout.titleSize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        Gap(layout.captionGap),
        SizedBox(
          height: layout.metadataHeight,
          child: tagsBelow ? null : metadata,
        ),
      ],
    );
    final canRecycle = widget.enabled && widget.onRecycleClip != null;
    final cover = FutureBuilder<HighlightCover?>(
      key: ValueKey(clip),
      future: _coverFor(clip),
      builder: (context, snapshot) {
        final image = _coverImage(context, snapshot.data?.image);
        // Use metadata returned while extracting the cover. A cached JPEG
        // alone should never force another probe just to populate a badge.
        final duration = snapshot.data?.video?.duration;
        if (duration == null || !tagsBelow && tags.isNotEmpty) return image;
        return Stack(
          fit: StackFit.expand,
          children: [
            image,
            Positioned(
              bottom: layout.compact ? 7 : 11,
              right: layout.compact ? 8 : 12,
              child: ClipDurationBadge(
                duration: duration,
                compact: layout.compact,
              ),
            ),
          ],
        );
      },
    );
    final coverOverlay = _buildCoverOverlay(clip, widget.ratings?.value[key]);
    final recycle = canRecycle ? () => _recycleClip(clip.path) : null;
    final thumbnail = Stack(
      fit: StackFit.expand,
      children: [
        cover,
        if (allowHover)
          ValueListenableBuilder<String?>(
            valueListenable: hover.visiblePath,
            child: coverOverlay,
            builder: (context, playingPath, child) => playingPath == clip.path
                ? IgnorePointer(child: ClipRect(child: hover.buildVideo()))
                : child!,
          )
        else
          coverOverlay,
      ],
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(coverInset, coverInset, coverInset, 0),
            child: ClipRRect(
              borderRadius: RecordingCardFrame.coverRadius,
              child: thumbnail,
            ),
          ),
        ),
        Padding(padding: captionPadding, child: caption),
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

    final tapSurface = RecordingCardTapSurface(
      onTap: open,
      canRecycle: canRecycle,
    );
    Widget buildCard(Listenable pointerActivity) {
      final selected = _samePath(clip.path, widget.selectedPath);
      return Semantics(
        button: true,
        enabled: widget.enabled,
        selected: selected,
        onTap: open,
        child: RecordingCardFrame(
          selected: selected,
          child: Stack(
            children: [
              content,
              Positioned.fill(
                child: recycle != null
                    ? VideoRecycleSource(
                        key: ValueKey(clip.path),
                        name: clip.name,
                        thumbnailBottomInset: captionHeight,
                        preview: cover,
                        onDragStart: _clearHover,
                        onRecycle: recycle,
                        destinations: _destinations(clip.path),
                        onMove: widget.onMoveClip == null
                            ? null
                            : (folder) => _moveClip((
                                path: clip.path,
                                key: key,
                              ), folder),
                        child: tapSurface,
                      )
                    : tapSurface,
              ),
              if (tagsBelow)
                Positioned(
                  bottom: captionPadding.bottom,
                  left: captionPadding.left,
                  right: captionPadding.right,
                  height: layout.metadataHeight,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        flex: gameInHeading || clip.game.isEmpty ? 2 : 1,
                        child: _buildCoverTags(tags, inline: true),
                      ),
                      const Gap(8),
                      Flexible(child: IgnorePointer(child: metadata)),
                    ],
                  ),
                )
              else if (tags.isNotEmpty)
                Positioned(
                  top: coverInset + 36,
                  left: coverInset + 8,
                  right: coverInset + 8,
                  bottom: captionHeight + PreviewSeekBar.hitHeight / 2 + 2,
                  child: _buildCoverTags(tags),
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
                                top: coverInset + 8,
                                start: coverInset + 8,
                                child: _GalleryPreviewVolume(
                                  audio: hover.audio,
                                  pointerActivity: pointerActivity,
                                  onAdjustmentChanged: trackPreviewAdjustment,
                                ),
                              ),
                              Positioned(
                                left: coverInset,
                                right: coverInset,
                                bottom:
                                    captionHeight -
                                    PreviewSeekBar.hitHeight / 2,
                                height: PreviewSeekBar.hitHeight,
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
            ],
          ),
        ),
      );
    }

    bool startHover() {
      if (!_hoverAllowed ||
          _movingPath != null ||
          _scrolling ||
          (_adjustingPreviewPath != null &&
              _adjustingPreviewPath != clip.path)) {
        return false;
      }
      hover.enter(clip.path);
      return true;
    }

    return RecordingCardMenu(
      key: ValueKey(clip.path),
      clip: clip,
      onOpen: open,
      playback: hover,
      onEditTags: widget.onEditClipTags == null
          ? null
          : () => widget.onEditClipTags!(clip),
      isNew: inLibrary ? isNew : null,
      onSetViewed: widget.onSetViewed == null
          ? null
          : (viewed) => widget.onSetViewed!(clip, viewed),
      onRecycle: recycle,
      probe: widget.probe,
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

  Widget _buildCoverTags(List<String> tags, {bool inline = false}) {
    final l10n = context.l10n;
    final chips = [
      for (final tag in tags)
        Semantics(
          hint: _filter.contains(tag)
              ? l10n.clipTagRemoveFilter(tag)
              : l10n.clipTagFilterBy(tag),
          child: ClipTagChip(
            label: tag,
            onTap: widget.enabled ? () => _toggleTag(tag) : null,
          ),
        ),
    ];
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: inline
          ? Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 7,
              children: [for (final chip in chips) Flexible(child: chip)],
            )
          : Align(
              alignment: AlignmentDirectional.bottomStart,
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                verticalDirection: VerticalDirection.up,
                clipBehavior: Clip.hardEdge,
                children: chips,
              ),
            ),
    );
  }

  Widget _buildCoverOverlay(GameplayRecordingClip clip, int? rating) {
    final event = HighlightEvent.fromFilename(clip.name);
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          runSpacing: 4,
          children: [
            if (event != null) _HighlightEventBadge(event: event),
            if (rating != null) ClipRatingBadge(rating: rating),
          ],
        ),
      ),
    );
  }
}

class _HighlightEventBadge extends StatelessWidget {
  const _HighlightEventBadge({required this.event});

  final HighlightEvent event;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    const ink = Color(0xFF171322);
    final isKill = event == HighlightEvent.kill;
    return ClipCoverBadge(
      label: isKill ? l10n.highlightsKillBadge : l10n.highlightsDeathBadge,
      background: isKill ? const Color(0xFFD5FF61) : const Color(0xFFFF8C99),
      foreground: ink,
      icon: PunkIcon(
        isKill ? PunkGlyph.crosshair : PunkGlyph.skull,
        size: ClipCoverBadge.iconSize,
        color: ink,
      ),
    );
  }
}

class _HoverHighlightCard extends StatefulWidget {
  const _HoverHighlightCard({
    super.key,
    required this.enabled,
    required this.scale,
    required this.onHover,
    this.onExit,
    this.isAdjustingPreview,
    required this.builder,
  });

  final bool enabled;
  final double scale;
  final bool Function() onHover;
  final VoidCallback? onExit;
  final bool Function()? isAdjustingPreview;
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
    widget.onExit?.call();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return MouseRegion(
      onEnter: (_) => _hover(),
      onHover: (_) => _hover(),
      onExit: (_) {
        _pointerInside = false;
        if (widget.isAdjustingPreview?.call() != true) _endHover();
      },
      child: NotificationListener<_PreviewAdjustmentEnded>(
        onNotification: (_) {
          if (!_pointerInside) {
            // Let the slider apply its final value before leaving the card.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted &&
                  !_pointerInside &&
                  widget.isAdjustingPreview?.call() != true) {
                _endHover();
              }
            });
          }
          return true;
        },
        child: AnimatedScale(
          scale: _hovering && !reduceMotion ? widget.scale : 1,
          duration: PunkMotion.duration(context),
          curve: Curves.easeOutCubic,
          child: widget.builder(_pointerActivity),
        ),
      ),
    );
  }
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

class _PreviewScrubber extends StatelessWidget {
  const _PreviewScrubber({
    required this.path,
    required this.playback,
    required this.onScrubChanged,
  });

  final String path;
  final GalleryHoverPlayback playback;
  final ValueChanged<bool> onScrubChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: playback.progress,
      builder: (context, progress, _) => PreviewSeekBar(
        position: progress.position,
        duration: progress.duration,
        label: context.l10n.highlightsPreviewPosition,
        onSeek: (position) {
          playback.seek(path, position);
          _PreviewAdjustmentEnded().dispatch(context);
        },
        onScrubChanged: onScrubChanged,
      ),
    );
  }
}

class _GalleryEmblem extends StatelessWidget {
  const _GalleryEmblem({required this.icon, required this.tint});

  final PunkGlyph icon;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 112,
      height: 82,
      child: Center(
        child: PunkSurface(
          radius: 22,
          depth: PunkDepth.inset,
          padding: const EdgeInsets.all(9),
          child: PunkSurface(
            radius: 16,
            padding: const EdgeInsets.symmetric(horizontal: 21, vertical: 12),
            child: PunkIcon(icon, size: 32, color: tint),
          ),
        ),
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
