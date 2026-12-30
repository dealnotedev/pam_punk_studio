import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../catalog/clip_file_key.dart';
import 'gameplay_recording_library.dart';

class HighlightsGalleryController
    extends ValueNotifier<GameplayRecordingScan?> {
  HighlightsGalleryController({
    required this._library,
    this._loadInitialHistory,
    Stream<FileSystemEvent> Function(String path)? watchDirectory,
    DateTime Function()? now,
    this._watchDebounce = const Duration(milliseconds: 300),
    this._reconciliationInterval = const Duration(minutes: 2),
    this._fallbackInterval = const Duration(seconds: 15),
  }) : _watchDirectory = watchDirectory ?? _watchRecursively,
       _now = now ?? DateTime.now,
       super(null);

  static const _maxWatchDelay = Duration(seconds: 2);
  static const _maxPendingPaths = 1024;

  final RecordingLibrary _library;
  Future<void> Function(Set<ClipFileKey> found, DateTime startedAt)?
  _loadInitialHistory;
  final Stream<FileSystemEvent> Function(String path) _watchDirectory;
  final DateTime Function() _now;
  final Duration _watchDebounce;
  final Duration _reconciliationInterval;
  final Duration _fallbackInterval;
  final _watchers = <String, StreamSubscription<FileSystemEvent>>{};
  final _scanUpdates = ValueNotifier(0);
  Map<String, Set<String>> _pendingChanges = {};
  int _pendingPathCount = 0;
  Timer? _debounceTimer;
  Timer? _batchDeadline;
  Timer? _reconciliationTimer;
  Timer? _watchRetryTimer;
  Timer? _recordingTimer;
  DateTime? _lastFullAttempt;
  DateTime? _lastWatchRetry;
  Future<void>? _refreshWork;
  bool _fullRequested = false;
  bool _scanningFull = false;
  bool _discoveryRequested = false;
  bool _changesRequested = false;
  bool _needsReconciliation = false;
  bool _started = false;
  bool _active = true;
  bool _disposed = false;
  int _fileRevision = 0;
  String? _publishingRecycledPath;
  String? _publishingRemovedFolderPath;

  /// The deleted path during its synchronous notification to visible galleries.
  String? get publishingRecycledPath => _publishingRecycledPath;

  /// The folder path during its synchronous removal notification.
  String? get publishingRemovedFolderPath => _publishingRemovedFolderPath;

  /// Includes complete scans that leave the visible recording list unchanged.
  Listenable get scanUpdates => _scanUpdates;

  bool get _automatic => _started && _active && !_disposed;

  void start() {
    if (_disposed || _started) return;
    _started = true;
    _syncWatchers();
    if (_active) _resumeAutomaticRefresh();
  }

  /// Pauses scans while retaining watch events received by a hidden gallery.
  void setActive(bool active) {
    if (_disposed || _active == active) return;
    _active = active;
    if (!_started) return;
    if (active) {
      _resumeAutomaticRefresh();
    } else {
      _cancelAutomaticTimers();
    }
  }

  void _resumeAutomaticRefresh() {
    if (_scanningFull || _fullRequested) return;
    final lastAttempt = _lastFullAttempt;
    if (_needsReconciliation ||
        lastAttempt == null ||
        _now().difference(lastAttempt) >= _reconciliationInterval) {
      _background(refresh(discover: true));
      return;
    }
    _scheduleReconciliation();
    _scheduleWatchRetry();
    if (_pendingChanges.isNotEmpty) {
      _flushChanges();
    } else {
      _scheduleRecordingCheck();
    }
  }

  /// Requests a complete scan and optionally refreshes source discovery.
  Future<void> refresh({bool discover = false}) {
    if (_disposed) return Future.value();
    if (!_scanningFull || discover) {
      _fullRequested = true;
      _discoveryRequested |= discover;
    }
    return _ensureRefresh();
  }

  Future<void> _ensureRefresh() =>
      _refreshWork ??= Future<void>.microtask(_refresh);

  Future<void> _refresh() async {
    try {
      while (!_disposed && (_fullRequested || _changesRequested)) {
        final full = _fullRequested;
        final discover = _discoveryRequested;
        final revision = _fileRevision;
        final changes = _pendingChanges;
        _pendingChanges = {};
        _pendingPathCount = 0;
        _cancelBatchTimers();
        _recordingTimer?.cancel();
        _fullRequested = false;
        _discoveryRequested = false;
        _changesRequested = false;
        _scanningFull = full;
        if (full) {
          _needsReconciliation = false;
          _reconciliationTimer?.cancel();
          _watchRetryTimer?.cancel();
        }
        bool isCancelled() => _disposed || _fullRequested;
        final startedAt = _now();
        final next = full
            ? await _library.scan(discover: discover, isCancelled: isCancelled)
            : await _library.scanChanges(changes, isCancelled: isCancelled);
        if (_disposed) return;
        if (_fullRequested || revision != _fileRevision) continue;
        if (full) {
          // Buffer any filesystem changes while the initial catalog check runs.
          _syncWatchers();
          if (_loadInitialHistory case final loadHistory?) {
            _loadInitialHistory = null;
            try {
              await loadHistory({
                for (final folder in next.folders)
                  for (final clip in folder.clips) clip.fileKey,
              }, startedAt);
            } catch (error) {
              debugPrint('Could not load initial viewing history: $error');
            }
            if (_disposed) return;
            if (_fullRequested || revision != _fileRevision) continue;
          }
          _lastFullAttempt = _now();
          _scheduleReconciliation();
          _scheduleWatchRetry();
        }
        _scanningFull = false;
        _scheduleRecordingCheck();
        final changed = !_sameScan(value, next);
        if (changed) value = next;
        if (!_disposed && (full || changed)) _scanUpdates.value++;
      }
    } catch (_) {
      if (!_disposed) {
        _needsReconciliation = true;
        _lastFullAttempt = _now();
        _scheduleReconciliation();
      }
      rethrow;
    } finally {
      _scanningFull = false;
      _refreshWork = null;
    }
  }

  void _syncWatchers() {
    if (!_started) return;
    _lastWatchRetry = _now();
    final roots = _library.watchRoots.toSet();
    for (final path in _watchers.keys.toList()) {
      if (!roots.contains(path)) _cancelWatch(path);
    }
    for (final path in roots) {
      if (!_watchers.containsKey(path)) _startWatch(path);
    }
  }

  void _startWatch(String path) {
    try {
      late final StreamSubscription<FileSystemEvent> subscription;
      subscription = _watchDirectory(path).listen(
        (event) {
          if (identical(_watchers[path], subscription)) {
            _onWatchEvent(path, event);
          }
        },
        onError: (Object _, StackTrace _) => _watchLost(path, subscription),
        onDone: () => _watchLost(path, subscription),
        cancelOnError: true,
      );
      _watchers[path] = subscription;
    } on FileSystemException {
      // The reconciliation timer covers unavailable roots.
    } on UnsupportedError {
      // Recursive watch is unavailable on some filesystems or platforms.
    }
  }

  void _watchLost(String path, StreamSubscription<FileSystemEvent> watcher) {
    if (!identical(_watchers[path], watcher)) return;
    _cancelWatch(path);
    _scheduleWatchRetry();
  }

  void _cancelWatch(String path) {
    final watcher = _watchers.remove(path);
    if (watcher != null) _background(watcher.cancel());
  }

  void _onWatchEvent(String root, FileSystemEvent event) {
    // Updating a file can also emit a metadata-only change for its directory.
    if (event is FileSystemModifyEvent &&
        (event.isDirectory || !acceptsGameplayRecordingVideo(event.path))) {
      return;
    }
    _bufferChange(root, event.path);
    if (event case FileSystemMoveEvent(destination: final destination?)) {
      _bufferChange(root, destination);
    }
    if (!_automatic) return;
    _batchDeadline ??= Timer(_maxWatchDelay, _flushChanges);
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_watchDebounce, _flushChanges);
  }

  void _bufferChange(String root, String path) {
    if (_needsReconciliation) return;
    final absolute = File(path).absolute.path;
    final normalized = Platform.isWindows
        ? absolute.replaceAll('/', r'\')
        : absolute;
    if (!_pendingChanges.putIfAbsent(root, () => {}).add(normalized)) return;
    _pendingPathCount++;
    if (_pendingPathCount > _maxPendingPaths) {
      _pendingChanges.clear();
      _pendingPathCount = 0;
      _needsReconciliation = true;
    }
  }

  void _flushChanges() {
    _cancelBatchTimers();
    if (_needsReconciliation) {
      _background(refresh(discover: true));
    } else {
      _changesRequested = true;
      _background(_ensureRefresh());
    }
  }

  void _scheduleReconciliation() {
    _reconciliationTimer?.cancel();
    if (!_automatic) return;
    final lastAttempt = _lastFullAttempt ?? _now();
    final due = lastAttempt.add(_reconciliationInterval).difference(_now());
    _reconciliationTimer = Timer(
      due,
      () => _background(refresh(discover: true)),
    );
  }

  void _scheduleWatchRetry() {
    _watchRetryTimer?.cancel();
    if (!_automatic || _watchers.length == _library.watchRoots.length) return;
    final lastAttempt = _lastWatchRetry ?? _now();
    final due = lastAttempt.add(_fallbackInterval).difference(_now());
    _watchRetryTimer = Timer(due, _recheckUnwatchedRoots);
  }

  void _recheckUnwatchedRoots() {
    for (final root in _library.watchRoots) {
      if (!_watchers.containsKey(root)) _bufferChange(root, root);
    }
    _syncWatchers();
    _scheduleWatchRetry();
    _flushChanges();
  }

  void _scheduleRecordingCheck() {
    _recordingTimer?.cancel();
    if (!_automatic) return;
    final next = _library.nextRecordingCheck;
    if (next == null) return;
    final due = next.difference(_now());
    _recordingTimer = Timer(due, _flushChanges);
  }

  void _cancelBatchTimers() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _batchDeadline?.cancel();
    _batchDeadline = null;
  }

  void _cancelAutomaticTimers() {
    _cancelBatchTimers();
    _recordingTimer?.cancel();
    _reconciliationTimer?.cancel();
    _watchRetryTimer?.cancel();
  }

  void _background(Future<void> work) {
    unawaited(
      work.catchError((Object error) {
        debugPrint('Could not refresh recording folders: $error');
      }),
    );
  }

  Future<RecordingFolderCoverage> folderCoverage(String folderPath) =>
      _library.folderCoverage(folderPath);

  Future<void> addFolder(String path) async {
    if (_disposed) return;
    if (await _library.addFolder(path)) await refresh(discover: true);
  }

  Future<void> refreshFromUser() async {
    if (_disposed) return;
    await _library.retrySettings();
    await refresh(discover: true);
  }

  Future<RecordingFolderRemoval?> removeFolder(String path) async {
    if (_disposed) return null;
    final removed = await _library.removeFolder(path);
    if (removed == null || _disposed) return null;

    // Replace any scan that may have started before the exclusion was saved.
    _background(refresh(discover: true));
    _publishingRemovedFolderPath = path;
    try {
      final next = value?.withoutFolder(path);
      if (identical(next, value)) {
        // A scrolling gallery may still be displaying an older scan.
        notifyListeners();
      } else {
        value = next;
      }
    } finally {
      _publishingRemovedFolderPath = null;
    }
    return removed;
  }

  Future<void> restoreFolder(RecordingFolderRemoval removal) async {
    if (_disposed) return;
    if (await _library.restoreFolder(removal)) await refresh(discover: true);
  }

  /// Recheck both sides together, even on drives without a working watcher.
  /// A scan in flight may still have read the old file.
  Future<void> refreshAfterMove(String path, {String? destination}) {
    if (_disposed) return Future.value();
    _fileRevision++;
    if (!_scanningFull) {
      for (final root in _library.watchRoots) {
        if (_contains(root, path)) _bufferChange(root, path);
        if (destination != null && _contains(root, destination)) {
          _bufferChange(root, destination);
        }
      }
    }
    if (_scanningFull || _needsReconciliation || _pendingChanges.isEmpty) {
      return refresh(discover: _scanningFull);
    }
    _cancelBatchTimers();
    _changesRequested = true;
    return _ensureRefresh();
  }

  void removeRecycledClip(String path) {
    if (_disposed) return;
    _background(refreshAfterMove(path));
    _publishingRecycledPath = path;
    try {
      final next = value?.withoutClip(path);
      if (identical(next, value)) {
        // A scrolling gallery may still be displaying an older scan.
        notifyListeners();
      } else {
        value = next;
      }
    } finally {
      _publishingRecycledPath = null;
    }
  }

  static Stream<FileSystemEvent> _watchRecursively(String path) =>
      Directory(path).watch(recursive: true);

  static bool _contains(String root, String path) {
    if (Platform.isWindows) {
      root = root.replaceAll('/', r'\').toLowerCase();
      path = path.replaceAll('/', r'\').toLowerCase();
    }
    final separator = Platform.pathSeparator;
    final prefix = root.endsWith(separator) ? root : '$root$separator';
    return path.startsWith(prefix);
  }

  bool _sameScan(GameplayRecordingScan? previous, GameplayRecordingScan next) {
    if (previous == null ||
        previous.hasUnreadableFolders != next.hasUnreadableFolders ||
        previous.folders.length != next.folders.length) {
      return false;
    }
    for (var index = 0; index < next.folders.length; index++) {
      final first = previous.folders[index];
      final second = next.folders[index];
      if (first.path != second.path ||
          !listEquals(first.kinds, second.kinds) ||
          !listEquals(first.clips, second.clips)) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _scanUpdates.dispose();
    _cancelAutomaticTimers();
    for (final path in _watchers.keys.toList()) {
      _cancelWatch(path);
    }
    super.dispose();
  }
}
