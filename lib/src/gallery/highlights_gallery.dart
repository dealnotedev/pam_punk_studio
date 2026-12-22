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
import '../export/export_result_sheet.dart';
import '../media/video_engine.dart';
import '../phone_transfer/phone_transfer_error.dart';
import '../phone_transfer/phone_transfer_snapshot.dart' show TransferFailure;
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
import 'recording_groups.dart';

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
    this.ratings,
    this.catalogClipPaths,
    this.tags,
    this.missingClips,
    this.onLocateMissingClip,
    this.onSearchMissingClip,
    this.onRemoveMissingClip,
    this.busyMissingClipId,
    this.showMissingClipActions = true,
    this.onPickVideo,
    this.homeNotice,
    this.enabled = true,
    this.showRatedSort = true,
    this.controller,
    this.history,
    this.onSendExportToPhone,
    this.probeExport,
    this.previewAudio,
    this.discoverSources,
    this.openFolder,
    this.createHoverPlayback,
    this.missingCoverCacheDirectory,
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
  final ValueListenable<Map<ClipFileKey, int>>? ratings;

  /// Supplies original paths from the same snapshot as [ratings] and [tags].
  final Map<ClipFileKey, String> Function()? catalogClipPaths;

  final ValueListenable<Map<ClipFileKey, List<String>>>? tags;
  final ValueListenable<List<CatalogClip>>? missingClips;
  final ValueChanged<CatalogClip>? onLocateMissingClip;
  final ValueChanged<CatalogClip>? onSearchMissingClip;
  final ValueChanged<CatalogClip>? onRemoveMissingClip;
  final int? busyMissingClipId;
  final bool showMissingClipActions;
  final VoidCallback? onPickVideo;
  final Widget? homeNotice;
  final bool enabled;
  final bool showRatedSort;
  final HighlightsGalleryController? controller;
  final LibraryHistory? history;
  final Future<TransferFailure?> Function(
    BuildContext context,
    GameplayRecordingClip clip,
  )?
  onSendExportToPhone;
  final Future<VideoInfo> Function(String path)? probeExport;
  final GalleryPreviewAudio? previewAudio;
  @visibleForTesting
  final Directory? missingCoverCacheDirectory;
  @visibleForTesting
  final Future<List<GameplayRecordingSource>> Function()? discoverSources;
  @visibleForTesting
  final Future<void> Function(String path)? openFolder;
  @visibleForTesting
  final GalleryHoverPlayback Function()? createHoverPlayback;

  @override
  State<HighlightsGallery> createState() => _HighlightsGalleryState();
}

typedef _GalleryCardLocation = ({GlobalKey grid, String path});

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
  static const _homeGridPadding = EdgeInsets.fromLTRB(
    14,
    GallerySectionHeader.gridTop,
    14,
    14,
  );
  static const _homeCardReferenceWidth = 275.0;
  static const _homeCardScale = 1.15;
  static const _singleCardMaxWidth = 550.0;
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
  final _ratedGrid = GlobalKey();
  final _filteredGrid = GlobalKey();
  final _libraryGrid = GlobalKey();
  final _filter = GalleryTagFilter();
  final _searchFocus = FocusNode(debugLabel: 'Search tags');
  ShortcutRegistryEntry? _searchShortcut;
  ({double position, double? home})? _beforeFilter;
  final _scrollController = ScrollController();
  Future<void> _coverQueue = Future<void>.value();
  ({String path, Future<File?> result})? _activeCover;
  late HighlightsGalleryController _controller;
  GameplayRecordingScan? _visibleScan;
  Set<String> _collapsedFolders = const {};
  List<GameplayRecordingClip> _ratedClips = const [];
  LibraryLayout? _layout;
  LibrarySection _selected = LibrarySection.all;
  LibrarySection get _section => _filter.active
      ? LibrarySection.search
      : _layout == null
      ? LibrarySection.sources
      : _selected;
  bool get _inEditor => _layout?.showQueue == true;
  List<GameplayRecordingClip> _recordings = const [];
  Map<ClipFileKey, GameplayRecordingClip> _byCreation = const {};
  List<GameplayRecordingClip> _unseen = const [];
  List<List<GameplayRecordingClip>> _sessions = const [];
  List<GameplayRecordingClip> get _exports =>
      widget.history?.exports ?? const [];
  // Membership lasts for one visit, including opens from Ctrl+O or another window.
  final _newVisit = <ClipFileKey>{};
  int _unseenCount = 0;
  late Listenable _catalogUpdates;
  int _catalogRevision = 0;
  Map<ClipFileKey, GameplayRecordingClip> _available = const {};
  RatedClipSort _ratedSort = RatedClipSort.highestRated;
  bool _ratedExpanded = false;
  _GalleryCardLocation? _openedCard;
  _GalleryCardLocation? _hoveredCard;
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
    _listenToCatalog();
    widget.history?.addListener(_historyChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final previous = _layout;
    _layout = LibraryLayout.maybeOf(context);
    if (previous?.showQueue != _layout?.showQueue) {
      _clearHoverAfterFrame();
      if (_layout?.showQueue == false) _openedCard = null;
    }
    _restoreCollapsedFolders();
    _syncGalleryVisibility();
  }

  @override
  void didUpdateWidget(covariant HighlightsGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.history != oldWidget.history) {
      oldWidget.history?.removeListener(_historyChanged);
      widget.history?.addListener(_historyChanged);
      _newVisit.clear();
      _loadViewed();
      _updateUnseen();
    }
    if (oldWidget.loadCover != widget.loadCover) _covers.clear();
    if (oldWidget.ratings != widget.ratings ||
        oldWidget.tags != widget.tags ||
        oldWidget.missingClips != widget.missingClips ||
        oldWidget.catalogClipPaths != widget.catalogClipPaths) {
      _catalogUpdates.removeListener(_onCatalogChanged);
      _listenToCatalog();
      if (widget.tags == null) _filter.clear();
      _updateCatalogClips();
    }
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
    widget.history?.removeListener(_historyChanged);
    _catalogUpdates.removeListener(_onCatalogChanged);
    _searchShortcut?.dispose();
    _searchFocus.dispose();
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
        _newVisit.clear();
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
        (_scrolling || _belowTop)) {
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

  void _replaceVisibleScan(
    GameplayRecordingScan? scan, {
    String? recycledPath,
  }) {
    _visibleScan = scan;
    _recordings = sortedRecordings(
      scan?.folders.expand((folder) => folder.clips) ?? const [],
    );
    _sessions = groupRecordingSessions(_recordings);
    final created = _recordings.toList()
      ..sort((a, b) {
        final order = b.created.compareTo(a.created);
        return order == 0 ? a.path.compareTo(b.path) : order;
      });
    _byCreation = {for (final clip in created) _keyOf(clip): clip};
    _newVisit.removeWhere((key) => !_byCreation.containsKey(key));
    _loadViewed();
    _updateUnseen();
    final folders = {
      for (final folder in scan?.folders ?? const <GameplayRecordingFolder>[])
        folder.path,
    };
    _folderGrids.removeWhere((path, _) => !folders.contains(path));
    _updateCatalogClips(recycledPath: recycledPath);
  }

  void _listenToCatalog() {
    _catalogUpdates = Listenable.merge([
      widget.ratings,
      widget.tags,
      widget.missingClips,
    ])..addListener(_onCatalogChanged);
  }

  void _onCatalogChanged() {
    if (_filter.active || _hoveredCard?.grid == _ratedGrid) _clearHover();
    setState(_updateCatalogClips);
  }

  void _updateCatalogClips({String? recycledPath}) {
    final revision = ++_catalogRevision;
    final scores = widget.ratings?.value ?? const <ClipFileKey, int>{};
    final tags = widget.tags?.value ?? const <ClipFileKey, List<String>>{};
    if (scores.isEmpty && widget.tags == null) {
      _applyCatalogClips(const {});
      return;
    }

    final paths =
        widget.catalogClipPaths?.call() ?? const <ClipFileKey, String>{};
    final missing = {
      for (final clip in widget.missingClips?.value ?? const <CatalogClip>[])
        clip.key,
    };
    final scanned = <ClipFileKey, GameplayRecordingClip>{};
    final scannedPaths = <String>{};
    for (final folder in _visibleScan?.folders ?? const []) {
      for (final clip in folder.clips) {
        if (_samePath(clip.path, recycledPath)) continue;
        final key = clipFileKey(clip.path, clip.size, clip.modified);
        if (missing.contains(key)) continue;
        // Untagged also includes files that have never been opened or rated.
        if (widget.tags != null || scores.containsKey(key)) {
          scanned.putIfAbsent(key, () => clip);
        }
        if (paths.isNotEmpty) scannedPaths.add(key.pathKey);
      }
    }

    final detached = {
      for (final entry in paths.entries)
        if (!scannedPaths.contains(entry.key.pathKey) &&
            !missing.contains(entry.key) &&
            (scores.containsKey(entry.key) || tags.containsKey(entry.key)) &&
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
    final tags = widget.tags;
    if (tags != null) _filter.update(available, tags.value);
  }

  void _historyChanged() {
    setState(_updateUnseen);
  }

  void _loadViewed() {
    if (!_initialScan) unawaited(widget.history?.loadViewed(_byCreation.keys));
  }

  void _updateUnseen() {
    final visiting = _section == LibrarySection.unseen;
    _unseenCount = 0;
    _unseen = [];
    for (final entry in _byCreation.entries) {
      if (widget.history?.isUnseen(entry.key) ?? true) {
        _unseenCount++;
        if (visiting) _newVisit.add(entry.key);
      } else if (!_newVisit.contains(entry.key)) {
        continue;
      }
      _unseen.add(entry.value);
    }
  }

  static ClipFileKey _keyOf(GameplayRecordingClip clip) =>
      clipFileKey(clip.path, clip.size, clip.modified);

  void _selectSection(LibrarySection section) {
    if (!widget.enabled) return;
    _clearHover();
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _showLatestScan(force: true);
    setState(() {
      _selected = section;
      _openedCard = null;
      _beforeFilter = null;
      _filter.clear();
      _newVisit.clear();
      _updateUnseen();
    });
    if (section == LibrarySection.exports) unawaited(widget.history?.refresh());
  }

  List<GameplayRecordingClip> get _sectionClips => switch (_section) {
    LibrarySection.all => _recordings,
    LibrarySection.search => _filter.results,
    LibrarySection.unseen => _unseen,
    LibrarySection.rated => _ratedClips,
    LibrarySection.sessions => _sessions.expand((session) => session).toList(),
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
      final key = clipFileKey(clip.path, clip.size, clip.modified);
      scanned[key] = _available[key] ?? clip;
    }
    if (mapEquals(scanned, _available)) return;
    if (_filter.active || _hoveredCard?.grid == _ratedGrid) _clearHover();
    setState(() => _applyCatalogClips(scanned));
  }

  static Future<GameplayRecordingClip?> _readCatalogClip(
    ClipFileKey key,
    String path,
  ) async {
    try {
      final clip = await readGameplayRecordingClip(File(path));
      if (clip != null &&
          clipFileKey(clip.path, clip.size, clip.modified) == key) {
        return clip;
      }
    } on FileSystemException {
      // The original file may be offline.
    }
    return null;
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
      final byDate = b.clip.modified.compareTo(a.clip.modified);
      return byDate != 0 ? byDate : a.clip.path.compareTo(b.clip.path);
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
    if (_inEditor) {
      _revealGridClip(position, selection, _libraryGrid, _sectionClips);
      return;
    }
    if (_filter.active) {
      _revealGridClip(position, selection, _filteredGrid, _filter.results);
      return;
    }
    final openedCard = _openedCard;
    final preferRated =
        openedCard?.grid == _ratedGrid &&
        _samePath(selection, openedCard?.path);
    if (preferRated &&
        _revealGridClip(position, selection, _ratedGrid, _ratedClips)) {
      return;
    }
    for (final folder
        in _visibleScan?.folders ?? const <GameplayRecordingFolder>[]) {
      if (_revealGridClip(
        position,
        selection,
        _folderGrids[folder.path],
        folder.clips,
      )) {
        return;
      }
    }
    if (!preferRated) {
      _revealGridClip(position, selection, _ratedGrid, _ratedClips);
    }
  }

  bool _revealGridClip(
    ScrollPosition position,
    String selection,
    GlobalKey? key,
    List<GameplayRecordingClip> clips,
  ) {
    final grid = key?.currentContext?.findRenderObject();
    if (grid is! RenderSliverGrid || grid.geometry == null) return false;
    final index = clips.indexWhere((clip) => _samePath(clip.path, selection));
    if (index < 0) return false;
    // The selected card may be outside the lazy grid's built children.
    final grouped = key?.currentContext
        ?.findAncestorWidgetOfExactType<GroupedRecordingGrid>();
    final rowIndex = grouped?.rowForClip(index) ?? index;
    if (rowIndex < 0) return false;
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
    return true;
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
    _hoveredCard = null;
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

  Future<File?>? _cachedMissingCover(CatalogClip clip) {
    Future<File?>? inMemory;
    for (final entry in _covers.entries) {
      final source = entry.key;
      if (clipFileKey(source.path, source.size, source.modified) == clip.key) {
        inMemory = entry.value;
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

  Future<void> _recycleClip(_GalleryCardLocation card) async {
    final recycle = widget.onRecycleClip;
    if (recycle == null || _recyclingPath != null || !widget.enabled) return;
    final (grid: grid, path: path) = card;
    _recyclingPath = path;
    final replacementPath = _section == LibrarySection.exports
        ? null
        : _replacementFor(card);
    if (replacementPath != null && _samePath(path, _lastLayout?.selection)) {
      _openedCard = (grid: grid, path: replacementPath);
    }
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

  String? _replacementFor(_GalleryCardLocation card) {
    final folders = _visibleScan?.folders ?? const <GameplayRecordingFolder>[];
    final clips = card.grid == _libraryGrid
        ? _sectionClips
        : card.grid == _filteredGrid
        ? _filter.results
        : card.grid == _ratedGrid
        ? _ratedClips
        : folders
              .where((folder) => !_collapsedFolders.contains(folder.path))
              .expand((folder) => folder.clips);
    String? previousPath;
    var found = false;
    for (final clip in clips) {
      if (_samePath(clip.path, card.path)) {
        found = true;
      } else if (found) {
        return clip.path;
      } else {
        previousPath = clip.path;
      }
    }
    return found ? previousPath : null;
  }

  Widget _buildCover(BuildContext context, GameplayRecordingClip clip) {
    final theme = Theme.of(context);
    final placeholder = Center(
      child: PunkIcon(
        PunkGlyph.movie,
        size: 28,
        color: theme.textColorSecondary,
      ),
    );
    return ColoredBox(
      color: theme.galleryCoverSurface,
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
    final layout = _layout;
    final queue = layout?.showQueue == true;
    final sources = _section == LibrarySection.sources;
    final counts = {
      LibrarySection.all: _recordings.length,
      LibrarySection.unseen: _unseenCount,
      LibrarySection.rated: _ratedClips.length,
      LibrarySection.sessions: _sessions.length,
      LibrarySection.exports: _exports.length,
      LibrarySection.sources: folders.length,
    };
    final ratedClipCount = layout == null && _ratedExpanded
        ? _ratedClips.length
        : 0;
    final clipCount = switch (_section) {
      LibrarySection.search => _filter.results.length,
      LibrarySection.unseen => _unseen.length,
      LibrarySection.sessions => _recordings.length,
      LibrarySection.sources => folders.fold<int>(
        ratedClipCount,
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

    final content = LayoutBuilder(
      builder: (context, constraints) {
        _updateScrollForLayout(constraints.maxWidth, visible: _visible);
        final inset = queue
            ? 0.0
            : constraints.maxWidth >= 860
            ? 16.0
            : 12.0;
        final available = math.max(
          1.0,
          constraints.maxWidth - 2 * inset - _cardPadding.horizontal,
        );
        final referenceColumns = (available / _homeCardReferenceWidth)
            .floor()
            .clamp(1, 7);
        final referenceWidth =
            (available - (referenceColumns - 1) * _homeCardGap) /
            referenceColumns;
        final targetWidth = referenceWidth * _homeCardScale;
        final columns = layout != null
            ? referenceColumns
            : math.max(
                1,
                ((available + _homeCardGap) / (targetWidth + _homeCardGap))
                    .floor(),
              );
        final cardWidth = columns == 1
            ? math.min(available, _singleCardMaxWidth)
            : layout == null
            ? targetWidth
            : referenceWidth;
        final gridWidth = columns * cardWidth + (columns - 1) * _homeCardGap;
        final sideInset = inset + math.max(0.0, (available - gridWidth) / 2);
        final gridWidthWithPadding = constraints.maxWidth - 2 * sideInset;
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
                    if (widget.homeNotice case final notice? when !queue)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                        sliver: SliverToBoxAdapter(child: notice),
                      ),
                    if (!queue && warning != null)
                      SliverToBoxAdapter(child: warning),
                    if (widget.missingClips case final missingClips?
                        when !queue &&
                            (layout == null || _section == LibrarySection.all))
                      MissingClipsSection(
                        clips: _filter.active ? const [] : missingClips.value,
                        cachedCover: _cachedMissingCover,
                        showActions: widget.showMissingClipActions,
                        onLocate: widget.enabled
                            ? widget.onLocateMissingClip
                            : null,
                        onSearch: widget.enabled
                            ? widget.onSearchMissingClip
                            : null,
                        onRemove: widget.enabled
                            ? widget.onRemoveMissingClip
                            : null,
                        busyClipId: widget.busyMissingClipId,
                      ),
                    if (_filter.active)
                      SliverToBoxAdapter(child: _buildFilterBar()),
                    if (!queue && sources) ...[
                      if (layout == null && _ratedClips.isNotEmpty)
                        _buildRatedSection(
                          context,
                          gridWidthWithPadding,
                          columns: columns,
                        ),
                      if (folders.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _buildEmpty(context),
                        )
                      else
                        ..._buildFolderSlivers(
                          context,
                          folders,
                          gridWidthWithPadding,
                          columns: columns,
                          hover: _hoverPlayback,
                          ratedClipCount: ratedClipCount,
                        ),
                    ] else if (clipCount == 0) ...[
                      if (!queue || _filter.active)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _filter.active
                              ? _buildNoTagMatches(context)
                              : _buildSectionEmpty(context),
                        ),
                    ] else if (_section == LibrarySection.exports)
                      _buildExports(gridWidth)
                    else ...[
                      if (!queue && _section == LibrarySection.rated)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: GallerySectionHeader.padding.copyWith(
                              top: 4,
                            ),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: RatedClipSortToggle(
                                value: _ratedSort,
                                onChanged: widget.enabled
                                    ? _changeRatedSort
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      _buildClipSliver(
                        context,
                        _section == LibrarySection.sessions
                            ? _recordings
                            : _sectionClips,
                        gridWidthWithPadding,
                        key: queue
                            ? _libraryGrid
                            : switch (_section) {
                                LibrarySection.rated => _ratedGrid,
                                LibrarySection.search => _filteredGrid,
                                _ => _libraryGrid,
                              },
                        columns: columns,
                        clipOffset: 0,
                        hover: _hoverPlayback,
                        grouped:
                            _section == LibrarySection.all ||
                            _section == LibrarySection.unseen ||
                            _section == LibrarySection.sessions,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
    final scrollbar = ScrollbarTheme.of(context);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context, clipCount),
        Expanded(
          child: ScrollbarTheme(
            data: queue
                ? scrollbar.copyWith(
                    thickness: const WidgetStatePropertyAll(6),
                    crossAxisMargin: 2,
                  )
                : scrollbar,
            child: content,
          ),
        ),
      ],
    );
    if (layout == null) return body;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!queue)
          SizedBox(
            width: layout.paneWidth,
            child: LibrarySidebar(
              selected: _section,
              counts: counts,
              onSelected: _selectSection,
              compact: layout.compact,
              storagePath: widget.history?.exportDirectory.path,
            ),
          ),
        Expanded(child: body),
      ],
    );
  }

  Widget _buildSectionEmpty(BuildContext context) {
    final l10n = context.l10n;
    final message = switch (_section) {
      LibrarySection.unseen when _recordings.isNotEmpty => l10n.libraryNoNew,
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

  void _previewExport(GameplayRecordingClip clip) {
    if (!widget.enabled || !_routeIsCurrent) return;
    final send = widget.onSendExportToPhone;
    unawaited(
      showSavedExportSheet(
        context,
        output: File(clip.path),
        sizeBytes: clip.size,
        sendToPhone: send == null ? null : (sheet, _) => send(sheet, clip),
      ),
    );
  }

  Future<void> _sendExport(GameplayRecordingClip clip) async {
    final failure = await widget.onSendExportToPhone?.call(context, clip);
    if (mounted && failure != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(failure.message(context.l10n))));
    }
  }

  Widget _buildExports(double width) {
    final files = _exports;
    final canRecycle = widget.enabled && widget.onRecycleClip != null;
    final hoverScale = _cardHoverScale(width);
    Widget item(BuildContext context, int index) {
      final clip = files[index];
      final cover = _buildCover(context, clip);
      final card = (grid: _libraryGrid, path: clip.path);
      final row = ExportRecordingCard(
        clip: clip,
        cover: cover,
        canRecycle: canRecycle,
        onPreview: widget.enabled ? () => _previewExport(clip) : null,
        onSendToPhone: widget.onSendExportToPhone == null ? null : _sendExport,
        probe: widget.probeExport,
      );
      return _HoverHighlightCard(
        key: ValueKey(clip.path),
        enabled: _hoverAllowed,
        scale: hoverScale,
        onHover: () => !_scrolling && _recyclingPath == null,
        builder: (_) => canRecycle
            ? VideoRecycleSource(
                name: clip.name,
                preview: cover,
                onRecycle: () => _recycleClip(card),
                child: row,
              )
            : row,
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
      );
      return WorkspaceToolbar(
        child: widget.tags == null
            ? title
            : _buildSearch(compact: true, anchor: title),
      );
    }
    final home = _layout != null;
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
          final compactTitle = !home && constraints.maxWidth < 330;
          final wideHome = home && constraints.maxWidth >= 600;
          final title = home
              ? _section.label(context)
              : compactTitle
              ? l10n.highlightsCompactTitle
              : l10n.highlightsTitle;
          return Row(
            children: [
              if (wideHome) const Gap(14),
              if (_layout == null) ...[
                PunkIcon(
                  PunkGlyph.videoCamera,
                  size: 18,
                  color: theme.colorScheme.secondary,
                ),
                const Gap(8),
              ],
              Expanded(
                child: Semantics(
                  header: true,
                  label: compactTitle ? l10n.highlightsTitle : null,
                  excludeSemantics: compactTitle,
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compactTitle
                                ? 15
                                : wideHome
                                ? 24
                                : 20,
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
                      : (constraints.maxWidth * .32).clamp(200.0, 310.0),
                  child: _buildSearch(compact: compactSearch),
                ),
                Gap(compactSearch ? 5 : 14),
              ],
              if (pickVideo != null) ...[
                if (labeledOpen)
                  CustomButton(
                    text: l10n.openVideo,
                    tooltip: l10n.openVideoTooltip,
                    style: CustomButtonStyle.secondary,
                    prefixIcon: PunkGlyph.openVideo,
                    onTap: openVideo,
                  )
                else
                  RippleIcon(
                    tooltip: l10n.openVideoTooltip,
                    size: 16,
                    padding: 6,
                    borderRadius: BorderRadius.circular(8),
                    onTap: openVideo,
                    iconWidget: PunkIcon(
                      PunkGlyph.openVideo,
                      size: 16,
                      color: theme.textColorPrimary,
                    ),
                  ),
                const Gap(5),
              ],
              if (_section == LibrarySection.sources &&
                  home &&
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
                onTap: _initialScan ? null : () => unawaited(_refreshGallery()),
                iconWidget: PunkIcon(
                  PunkGlyph.refresh,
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

  Widget _buildRatedSection(
    BuildContext context,
    double maxWidth, {
    required int columns,
  }) {
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: _buildRatedHeader(context, maxWidth)),
        if (_ratedExpanded)
          _buildClipSliver(
            context,
            _ratedClips,
            maxWidth,
            key: _ratedGrid,
            columns: columns,
            clipOffset: 0,
            hover: _hoverPlayback,
          ),
      ],
    );
  }

  Widget _buildRatedHeader(BuildContext context, double maxWidth) {
    final l10n = context.l10n;
    final inlineSort =
        maxWidth >= 460 && MediaQuery.textScalerOf(context).scale(12) <= 15;
    final sortToggle = _ratedExpanded && widget.showRatedSort
        ? RatedClipSortToggle(
            value: _ratedSort,
            onChanged: widget.enabled ? _changeRatedSort : null,
          )
        : null;
    return GallerySectionHeader.collapsible(
      expanded: _ratedExpanded,
      onToggle: _toggleRatedSection,
      title: Text(l10n.highlightsRatedClips),
      subtitle: Text(l10n.highlightsFolderVideoCount(_ratedClips.length)),
      trailing: inlineSort ? sortToggle : null,
      below: inlineSort ? null : sortToggle,
    );
  }

  void _toggleRatedSection() {
    _clearHover();
    setState(() => _ratedExpanded = !_ratedExpanded);
    _showLatestScanAfterFrame();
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
    required GalleryHoverPlayback hover,
    required int ratedClipCount,
  }) {
    final compactFolderButton =
        maxWidth - GallerySectionHeader.padding.horizontal < 420 ||
        MediaQuery.textScalerOf(context).scale(12) > 18;
    var clipOffset = ratedClipCount;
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
    required bool compactButton,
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
    final count = folder.clips.length;
    return GallerySectionHeader.collapsible(
      expanded: expanded,
      onToggle: () => _toggleFolder(folder.path),
      title: Text(title),
      subtitle: Text.rich(pathSpan),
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
          if (!compactButton || _layout != null) ...[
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

  double get _cardGap => _inEditor ? 8 : _homeCardGap;

  // Neighboring cards can animate together, so each uses less than half a gap.
  double _cardHoverScale(double longestSide) =>
      math.min(1.02, 1 + (_cardGap - 2) / longestSide);

  Widget _buildClipSliver(
    BuildContext context,
    List<GameplayRecordingClip> clips,
    double maxWidth, {
    required GlobalKey key,
    required int columns,
    required int clipOffset,
    required GalleryHoverPlayback hover,
    bool grouped = false,
  }) {
    final textScaler = MediaQuery.textScalerOf(context);
    final titleHeight = (textScaler.scale(_clipNameSize) * _captionTextHeight)
        .ceilToDouble();
    final metadataHeight =
        (textScaler.scale(_clipMetadataSize) * _captionTextHeight)
            .ceilToDouble();
    final captionHeight =
        titleHeight + metadataHeight + _captionGap + _captionPadding.vertical;
    final available = (maxWidth - _cardPadding.horizontal).clamp(
      1.0,
      double.infinity,
    );
    final width = (available - (columns - 1) * _cardGap) / columns;
    final height = width / _coverAspectRatio + captionHeight;
    final hoverScale = _cardHoverScale(math.max(width, height));
    Widget card(BuildContext context, GameplayRecordingClip clip) => _buildClip(
      context,
      clip,
      grid: key,
      titleHeight: titleHeight,
      metadataHeight: metadataHeight,
      captionHeight: captionHeight,
      hoverScale: hoverScale,
      hover: hover,
      allowHover: _hoverAllowed,
    );
    if (grouped) {
      final sessions = _section == LibrarySection.sessions;
      return GroupedRecordingGrid(
        gridKey: key,
        contentWidth: available,
        narrow: _inEditor,
        groups: sessions
            ? _sessions
            : groupRecordingDates(
                clips,
                byCreation: _section == LibrarySection.unseen,
              ),
        byCreation: _section == LibrarySection.unseen,
        sessions: sessions,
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
        key: key,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: _homeCardGap,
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

  Widget _buildClip(
    BuildContext context,
    GameplayRecordingClip clip, {
    required GlobalKey grid,
    required double titleHeight,
    required double metadataHeight,
    required double captionHeight,
    required double hoverScale,
    required GalleryHoverPlayback hover,
    required bool allowHover,
  }) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final card = (grid: grid, path: clip.path);
    bool showsPreview(String? path) =>
        path == clip.path && _hoveredCard == card;
    final localizations = MaterialLocalizations.of(context);
    final stamp = _section == LibrarySection.unseen
        ? clip.created
        : clip.modified;
    final date = localizations.formatShortDate(stamp);
    final time = TimeOfDay.fromDateTime(stamp).format(context);
    final recordedAt = l10n.highlightsRecordedAt(date, time);
    final source = _section == LibrarySection.search
        ? _fileName(
            _folderPathSpan(
              File(clip.path).parent.path,
              l10n.highlightsPathUser,
              theme,
            ).toPlainText(),
          )
        : clip.game;
    final subtitle = source.isEmpty
        ? recordedAt
        : l10n.highlightsClipMetadata(source, recordedAt);
    final key = _keyOf(clip);
    final isNew =
        _layout != null &&
        _byCreation.containsKey(key) &&
        (widget.history?.isUnseen(key) ?? true);
    final caption = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: titleHeight,
          child: Row(
            children: [
              if (isNew) ...[
                Semantics(
                  label: l10n.libraryNewBadge,
                  excludeSemantics: true,
                  child: ClipCoverBadge(
                    label: l10n.libraryNewBadge.toUpperCase(),
                    background: theme.colorScheme.secondary,
                    foreground: theme.colorScheme.onSecondary,
                  ),
                ),
                const Gap(6),
              ],
              Expanded(
                child: Text(
                  clip.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: _clipNameSize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Gap(_captionGap),
        SizedBox(
          height: metadataHeight,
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
      ],
    );
    final canRecycle = widget.enabled && widget.onRecycleClip != null;
    final cover = _buildCover(context, clip);
    final tags = widget.tags?.value[key] ?? const <String>[];
    final coverOverlay = _buildCoverOverlay(clip, widget.ratings?.value[key]);
    final thumbnail = Stack(
      fit: StackFit.expand,
      children: [
        cover,
        if (allowHover)
          ValueListenableBuilder<String?>(
            valueListenable: hover.visiblePath,
            child: coverOverlay,
            builder: (context, playingPath, child) => showsPreview(playingPath)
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
        Expanded(child: thumbnail),
        Padding(padding: _captionPadding, child: caption),
      ],
    );
    final VoidCallback? open = widget.enabled
        ? () {
            _clearHover();
            _openedCard = card;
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
    Widget decorate(String? path, Widget child, Listenable pointerActivity) {
      final selected = _samePath(clip.path, path);
      return Semantics(
        button: true,
        enabled: widget.enabled,
        selected: selected,
        onTap: open,
        child: RecordingCardFrame(
          selectedCaptionHeight: selected ? captionHeight : null,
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
                        onRecycle: () => _recycleClip(card),
                        child: tapSurface,
                      )
                    : tapSurface,
              ),
              if (tags.isNotEmpty)
                Positioned(
                  top: 40,
                  left: 8,
                  right: 8,
                  bottom: captionHeight + PreviewSeekBar.hitHeight / 2 + 2,
                  child: _buildCoverTags(tags),
                ),
              if (allowHover)
                Positioned.fill(
                  child: ValueListenableBuilder<String?>(
                    valueListenable: hover.visiblePath,
                    builder: (context, playingPath, _) =>
                        !showsPreview(playingPath)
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
      if (_hoveredCard?.path == clip.path && _hoveredCard != card) {
        _clearHover();
      }
      _hoveredCard = card;
      hover.enter(clip.path);
      return true;
    }

    return KeyedSubtree(
      key: ValueKey(clip.path),
      child: _HoverHighlightCard(
        enabled: allowHover,
        scale: hoverScale,
        onHover: startHover,
        onExit: () {
          if (_hoveredCard != card) return;
          _hoveredCard = null;
          hover.leave(clip.path);
        },
        isAdjustingPreview: () => _adjustingPreviewPath == clip.path,
        builder: buildCard,
      ),
    );
  }

  Widget _buildCoverTags(List<String> tags) {
    final l10n = context.l10n;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: Align(
        alignment: AlignmentDirectional.bottomStart,
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          verticalDirection: VerticalDirection.up,
          clipBehavior: Clip.hardEdge,
          children: [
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
          ],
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
              child: PunkIcon(icon, size: 28, color: tint),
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
