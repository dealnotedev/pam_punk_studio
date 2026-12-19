import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../../catalog/clip_file_key.dart';
import '../../export/encoding_plan.dart';
import '../../media/video_engine.dart';
import '../effects/effect_kind.dart';
import '../sounds/sound_source.dart';
import '../time/time_edit.dart';
import '../time/time_map.dart';
import '../timeline_position.dart';
import 'caption.dart';
import 'caption_store.dart';

part 'output_ripple.dart';

typedef ProjectFraming = ({Duration start, Duration end, VideoCrop? crop});
typedef _Snapshot = ({
  List<Caption> layers,
  int? selection,
  int spanIndex,
  ProjectFraming framing,
  bool sourceMuted,
});

_Snapshot _empty(Duration duration) => (
  layers: const [],
  selection: null,
  spanIndex: 0,
  framing: (start: Duration.zero, end: duration, crop: null),
  sourceMuted: false,
);

enum ProjectLoadState {
  closed,
  loading,
  newProject,
  loaded,
  unavailable,
  damaged;

  bool get failed => this == unavailable || this == damaged;
}

/// A previous clip may still be saving while its replacement is loading.
final class CaptionReadFailure implements Exception {
  const CaptionReadFailure(this.cause);
  final Object cause;

  @override
  String toString() => 'Could not load layers: $cause';
}

/// One editor session. Layers are ordered from back to front.
final class CaptionController extends ChangeNotifier {
  CaptionController({
    CaptionStore? store,
    this.onFailure,
    this.loadStickers,
    this.loadSounds,
  }) : _store = store ?? CaptionStore();

  final CaptionStore _store;
  final ValueChanged<Object>? onFailure;
  final Future<void> Function(Set<String> ids)? loadStickers;
  final Future<void> Function(Set<String> ids)? loadSounds;
  final _undo = <_Snapshot>[];
  final _redo = <_Snapshot>[];
  final _unsaved = <ClipFileKey, CaptionProject>{};
  final _conflicts = <ClipFileKey>{};
  Future<void> _writes = Future.value();
  Timer? _debounce;
  bool _disposed = false;
  int _generation = 0;
  VideoInfo? _video;
  _Snapshot _current = _empty(Duration.zero);
  String? _projectId;
  _Snapshot? _gesture;
  Object? _coalesce;
  DateTime? _lastEdit;
  int _nextId = 1;
  int _nextGroupId = 1;
  ProjectLoadState _loadState = ProjectLoadState.closed;
  ClipFileKey? _sourceKey;

  ProjectLoadState get loadState => _loadState;
  bool get loading => _loadState == ProjectLoadState.loading;
  bool get canExportWithoutLayers =>
      !_disposed && _sourceKey != null && _loadState.failed;
  ClipFileKey? get sourceKey => _sourceKey;
  VideoInfo? get source => _video;
  bool get ready =>
      !_disposed &&
      (_loadState == ProjectLoadState.newProject ||
          _loadState == ProjectLoadState.loaded);
  Future<void> get pendingWrite => _writes;
  Set<ClipFileKey> get conflictedKeys => Set.unmodifiable(_conflicts);
  bool get hasRetryableWrites => _unsaved.length > _conflicts.length;
  bool get dirty =>
      _unsaved.isNotEmpty || _gesture != null && _gesture != _current;
  ProjectFraming get framing => _current.framing;
  bool get sourceMuted => _current.sourceMuted;
  Duration get duration => _video?.duration ?? Duration.zero;
  TimeMap? _map;
  List<Caption>? _mappedLayers;
  List<Caption> _mappedEdits = const [];

  /// Keep the playback clock stable while editing an overlay.
  TimeMap get timeMap {
    final cached = _map;
    final changed = !identical(_mappedLayers, layers);
    final edits = changed
        ? layers.where((l) => l.isTime).toList()
        : _mappedEdits;
    _mappedLayers = layers;
    if (cached != null &&
        cached.start == framing.start &&
        cached.end == framing.end &&
        (!changed || listEquals(edits, _mappedEdits))) {
      return cached;
    }
    _mappedEdits = edits;
    return _map = TimeMap(
      layers: edits,
      start: framing.start,
      end: framing.end,
    );
  }

  Duration get timelineDuration =>
      duration - (framing.end - framing.start) + timeMap.duration;
  double? get frameRate => _video?.averageFrameRate;
  List<Caption> get layers => _current.layers;
  Set<String> get historySoundIds => {
    for (final snapshot in [_current, ..._undo, ..._redo, ?_gesture])
      for (final layer in snapshot.layers) ?layer.soundId,
  };
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  bool get gestureActive => _gesture != null;

  // A handle or timecode field seeks to its own edge after applying the
  // change. Listeners must not seek to the start during that notification.
  bool _timelineSeekPending = false;
  bool get timelineSeekPending => _timelineSeekPending;

  T withTimelineSeek<T>(T Function() change) {
    final previous = _timelineSeekPending;
    _timelineSeekPending = true;
    try {
      return change();
    } finally {
      _timelineSeekPending = previous;
    }
  }

  int get selectedSpanIndex => _current.spanIndex;
  Caption timelineSpan(Caption layer) {
    final spans = timeMap.timelineSpans(layer);
    if (_current.selection != layer.id) return spans.first;
    return spans.elementAtOrNull(selectedSpanIndex) ?? spans.first;
  }

  int get _index => layers.indexWhere((l) => l.id == _current.selection);
  Caption? get selected {
    final i = _index;
    return i < 0 ? null : layers[i];
  }

  List<Caption> get selectedGroup {
    final id = selected?.groupId;
    if (id == null) return const [];
    return layers.where((layer) => layer.groupId == id).toList()..sort((a, b) {
      final order = a.start.compareTo(b.start);
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
  }

  Duration? get groupStart => _groupBounds()?.start;
  Duration? get groupEnd => _groupBounds()?.end;
  Duration? get timelineGroupStart => _groupBounds(timeline: true)?.start;
  Duration? get timelineGroupEnd => _groupBounds(timeline: true)?.end;

  ({Duration start, Duration end})? _groupBounds({bool timeline = false}) {
    final group = selectedGroup;
    if (group.isEmpty) return null;
    final spans = timeline || group.any((l) => l.outputTime)
        ? group.expand(timeMap.timelineSpans).toList()
        : group;
    return (
      start: spans.map((l) => l.start).reduce((a, b) => a < b ? a : b),
      end: spans.map((l) => l.end).reduce((a, b) => a > b ? a : b),
    );
  }

  bool get canMoveForward => _canMove(1);
  bool get canMoveBackward => _canMove(-1);
  bool get canDuplicate {
    final layer = selected;
    return layer != null && (!layer.isTime || _duplicateStart(layer) != null);
  }

  /// Time edits use half-open source intervals. Touching endpoints are valid.
  bool fitsTime(Duration start, Duration end, {int? exceptId}) =>
      ready &&
      start >= Duration.zero &&
      end > start &&
      end <= duration &&
      timeConflict(start, end, exceptId: exceptId) == null;

  Caption? timeConflict(
    Duration start,
    Duration end, {
    int? exceptId,
    int? exceptGroup,
  }) => layers
      .where(
        (other) =>
            other.isTime &&
            other.id != exceptId &&
            (exceptGroup == null || other.groupId != exceptGroup) &&
            start < other.end &&
            end > other.start,
      )
      .firstOrNull;

  /// Edges and drags stop at neighboring edits without jumping across one.
  ({Duration min, Duration max}) timeBounds(Caption layer) {
    var min = Duration.zero;
    var max = duration;
    for (final other in layers) {
      if (!other.isTime || other.id == layer.id) continue;
      if (other.end <= layer.start && other.end > min) min = other.end;
      if (other.start >= layer.end && other.start < max) max = other.start;
    }
    return (min: min, max: max);
  }

  bool _canMove(int direction) {
    final i = _index;
    final target = i + direction;
    return i >= 0 &&
        layers[i].isForeground &&
        target >= 0 &&
        target < layers.length &&
        layers[target].isForeground;
  }

  static bool _normalized(double value) => value >= 0 && value <= 1;

  Future<void> open(VideoInfo? video, {bool reload = false}) async {
    if (_disposed || !reload && identical(video, _video) && ready) return;
    final generation = ++_generation;
    // Only completed edits have a pending snapshot. Navigating away must
    // not commit the transient position of a pointer still held down.
    _gesture = null;
    final saved = _save();
    _sourceKey = null;
    _video = video;
    _projectId = null;
    _current = _empty(duration);
    _loadState = video == null
        ? ProjectLoadState.closed
        : ProjectLoadState.loading;
    _undo.clear();
    _redo.clear();
    _coalesce = null;
    notifyListeners();
    await saved;
    if (video == null || generation != _generation) return;
    try {
      final key = await _store.identify(video);
      if (generation != _generation) return;
      _sourceKey = key;
      final project = _unsaved[key] ?? await _store.readProject(key);
      if (generation != _generation) return;
      final restored = project?.layers ?? const <Caption>[];
      final start = project?.start ?? Duration.zero;
      final end = project?.end ?? duration;
      final crop = project?.crop;
      if (project != null && !project.fits(video)) {
        throw const FormatException('Project does not fit this recording');
      }
      await _prepareLayers(restored, generation);
      if (generation != _generation) return;
      _projectId = project?.projectId;
      _loadState = project == null
          ? ProjectLoadState.newProject
          : ProjectLoadState.loaded;
      _current = (
        layers: restored,
        selection: null,
        spanIndex: 0,
        framing: (start: start, end: end, crop: crop),
        sourceMuted: project?.sourceMuted ?? false,
      );
    } catch (error) {
      // Do not overwrite a project that we failed to read.
      if (generation == _generation) {
        _loadState = switch (error) {
          FormatException() || TypeError() => ProjectLoadState.damaged,
          _ => ProjectLoadState.unavailable,
        };
        onFailure?.call(CaptionReadFailure(error));
      }
    } finally {
      if (generation == _generation) {
        notifyListeners();
      }
    }
  }

  Future<void> _prepareLayers(List<Caption> restored, int generation) async {
    final stickers = <String>{};
    final sounds = <String>{};
    for (final layer in restored) {
      if (layer.id >= _nextId) _nextId = layer.id + 1;
      final group = layer.groupId;
      if (group != null && group >= _nextGroupId) _nextGroupId = group + 1;
      if (layer.stickerId case final id?) stickers.add(id);
      if (layer.soundId case final id?) sounds.add(id);
    }
    if (stickers.isNotEmpty) {
      await loadStickers?.call(stickers);
      if (generation != _generation) return;
    }
    if (sounds.isNotEmpty) await loadSounds?.call(sounds);
  }

  void select(int? id, {int? spanIndex}) {
    final same = _current.selection == id;
    if (!ready ||
        same && (spanIndex == null || spanIndex == _current.spanIndex) ||
        id != null && !layers.any((l) => l.id == id)) {
      return;
    }
    final index = spanIndex ?? 0;
    if (index < 0 ||
        index > 0 &&
            (id == null ||
                index >=
                    timeMap
                        .timelineSpans(layers.firstWhere((l) => l.id == id))
                        .length)) {
      return;
    }
    endGesture();
    _coalesce = null;
    _current = (
      layers: layers,
      selection: id,
      spanIndex: index,
      framing: framing,
      sourceMuted: sourceMuted,
    );
    notifyListeners();
  }

  void setSourceMuted(bool value) {
    if (!ready || value == sourceMuted) return;
    _updateRecording(framing, sourceMuted: value);
  }

  void setFraming({
    required Duration start,
    required Duration end,
    required VideoCrop? crop,
  }) {
    final next = (start: start, end: end, crop: crop);
    if (!ready ||
        next == framing ||
        start.isNegative ||
        end > duration ||
        end <= start ||
        (end - start < const Duration(milliseconds: 100) &&
            end - start < duration)) {
      return;
    }
    _updateRecording(next, sourceMuted: sourceMuted);
  }

  void _updateRecording(ProjectFraming frame, {required bool sourceMuted}) {
    final before = _current;
    _current = (
      layers: _ripple(layers, frame),
      selection: before.selection,
      spanIndex: before.spanIndex,
      framing: frame,
      sourceMuted: sourceMuted,
    );
    _coalesce = null;
    if (_gesture == null) _commit(before);
    notifyListeners();
  }

  void add({
    required Duration start,
    required Duration end,
    bool outputTime = false,
    String text = '',
    String? stickerId,
    EffectKind? effect,
    double? intensity,
  }) {
    if (!ready || effect != null && stickerId != null) return;
    final strength = intensity ?? effect?.defaultIntensity ?? 1.0;
    if (!_normalized(strength)) return;
    final limit = outputTime ? timelineDuration : duration;
    final from = clampTimelinePosition(start, Duration.zero, limit);
    final to = clampTimelinePosition(end, from, limit);
    if (from == to) return;
    final layer = Caption(
      id: _nextId++,
      text: effect?.label ?? text,
      start: from,
      end: to,
      outputTime: outputTime,
      stickerId: stickerId,
      effect: effect,
      intensity: effect == null ? 1 : strength,
      width: stickerId == null ? .8 : Caption.stickerWidth,
    );
    _insert(layer);
  }

  void addSound({
    required String id,
    required String label,
    required Duration start,
    required Duration end,
    required Duration duration,
    bool outputTime = false,
  }) {
    if (!ready || duration <= Duration.zero) return;
    final limit = outputTime ? timelineDuration : this.duration;
    final from = clampTimelinePosition(start, Duration.zero, limit);
    final to = clampTimelinePosition(end, from, limit);
    if (to <= from) return;
    final span = to - from;
    final available = id == SoundSource.censorId ? span : duration;
    final layer = Caption(
      id: _nextId,
      text: label,
      start: from,
      end: span > available ? from + available : to,
      outputTime: outputTime,
      soundId: id,
      soundDuration: available,
      duck: SoundSource.defaultDuck(id),
    );
    if (!layer.validSound) return;
    _nextId++;
    _insert(layer);
  }

  /// Use the exact result cursor, even if the decoder is displaying an
  /// earlier frame. Shorten the edit to fit the free footage ahead.
  ({Duration start, Duration end}) timeInsertionRange(
    TimeKind kind,
    Duration position,
  ) {
    final map = timeMap;
    final at = position >= map.timelineEnd
        ? stepTimelineFrame(map.end, frameRate, -1)
        : map.timeEditSource(position);
    final start = at < map.start ? map.start : at;
    var end = start + kind.duration;
    if (end > map.end) end = map.end;
    for (final layer in layers) {
      if (layer.isTime && layer.start > start && layer.start < end) {
        end = layer.start;
      }
    }
    return (start: start, end: end);
  }

  bool addTime({
    required TimeEdit timing,
    required Duration start,
    required Duration end,
  }) {
    final layer = Caption(
      id: _nextId,
      text: timing.kind.label,
      start: start,
      end: end,
      timing: timing,
    ).withPauseAnchor();
    if (!timing.isValid || !fitsTime(start, layer.end)) return false;
    _nextId++;
    _insert(layer);
    return true;
  }

  void _insert(Caption layer) =>
      _change(Caption.ordered([...layers, layer]), layer.id);

  /// Preset times are absolute. Keep only intersections with this recording,
  /// trim the sound source at the same point, and commit all children once.
  bool addPreset(String name, List<Caption> layers, {bool outputTime = false}) {
    if (!ready || layers.isEmpty || name.trim().isEmpty) return false;
    final timed = layers.any((layer) => layer.isTime);
    if (outputTime && timed) return false;
    final added = <Caption>[];
    for (final layer in layers) {
      if (layer.end <= layer.start) return false;
      final onResult = outputTime || layer.outputTime;
      // A mixed preset can itself extend the result. Validate its output
      // members against the new duration once all time edits are present.
      final limit = !onResult
          ? duration
          : timed
          ? layer.end
          : timelineDuration;
      final from = clampTimelinePosition(layer.start, Duration.zero, limit);
      var to = clampTimelinePosition(layer.end, from, limit);
      if (from == to) continue;
      if (layer.isSound) {
        final available = layer.soundDuration - layer.soundOffset;
        if (available <= Duration.zero) return false;
        if (to - layer.start > available) to = layer.start + available;
        if (to <= from) continue;
      }
      final item = layer
          .trimTo(from, to)
          .copyWith(
            id: _nextId + added.length,
            outputTime: onResult,
            groupId: _nextGroupId,
            groupName: name.trim(),
          );
      // Validate user-saved presets against the same schema as a reopened
      // recording before allowing any of the children into the undo stack.
      try {
        added.add(Caption.fromJson(item.toJson()));
      } on FormatException {
        return false;
      }
    }
    if (added.isEmpty) return false;
    final next = [...this.layers, ...added];
    if (!Caption.validTimeTrack(next) || !_groupFits(next, _nextGroupId)) {
      return false;
    }
    endGesture();
    _nextId += added.length;
    _nextGroupId++;
    _change(Caption.ordered(next), added.first.id);
    return true;
  }

  static bool _validGroupName(String label) =>
      label.isNotEmpty && label.characters.length <= Caption.maxLength;

  /// Membership changes together without reordering the rendering tracks.
  bool groupLayers(Set<int> ids, String name) {
    final label = name.trim();
    if (!ready || ids.length < 2 || !_validGroupName(label)) return false;
    final members = {
      for (final layer in layers)
        if (layer.groupId == null && ids.contains(layer.id)) layer.id,
    };
    if (members.length != ids.length) return false;
    final selection = members.contains(_current.selection)
        ? _current.selection
        : members.last;
    endGesture();
    final group = _nextGroupId++;
    _change([
      for (final layer in layers)
        if (members.contains(layer.id))
          layer.copyWith(groupId: group, groupName: label)
        else
          layer,
    ], selection);
    return true;
  }

  bool renameGroup(String name) {
    final layer = selected;
    final group = layer?.groupId;
    final label = name.trim();
    if (!ready || group == null || !_validGroupName(label)) return false;
    if (label == layer!.groupName) return true;
    endGesture();
    _change([
      for (final member in layers)
        member.groupId == group ? member.copyWith(groupName: label) : member,
    ], layer.id);
    return true;
  }

  void ungroup() {
    final group = selected?.groupId;
    if (group == null) return;
    _change([
      for (final layer in layers)
        layer.groupId == group ? layer.copyWith(clearGroup: true) : layer,
    ], _current.selection);
  }

  void removeGroup() {
    final group = selected?.groupId;
    if (group == null) return;
    _change(layers.where((l) => l.groupId != group).toList(), null);
  }

  bool _groupFits(List<Caption> next, int group) {
    final members = next.where((l) => l.groupId == group);
    late final map = TimeMap(
      layers: next,
      start: framing.start,
      end: framing.end,
    );
    late final limit = members.any((l) => l.isTime)
        ? duration + (map.timelineEnd - map.end)
        : timelineDuration;
    return members.every(
      (l) => !l.start.isNegative && l.end <= (l.outputTime ? limit : duration),
    );
  }

  bool moveGroup(
    Duration start, {
    bool timeline = false,
    ValueChanged<Caption>? onConflict,
  }) {
    final group = selected?.groupId;
    if (group == null) return false;
    final members = selectedGroup;
    final onResult = timeline || members.any((l) => l.outputTime);
    final bounds = _groupBounds(timeline: onResult)!;
    final limit = onResult ? timelineDuration : duration;
    final latest = limit - (bounds.end - bounds.start);
    final target = clampTimelinePosition(start, Duration.zero, latest);
    final delta = target - bounds.start;
    if (delta == Duration.zero) return true;
    final hasTime = members.any((l) => l.isTime);
    // A time edit cannot be used to invert its own new position: moving
    // through its pause would otherwise keep mapping back to the same frame.
    var sourceDelta = delta;
    if (onResult && hasTime) {
      final others = TimeMap(
        layers: layers.where((layer) => layer.groupId != group).toList(),
        start: framing.start,
        end: framing.end,
      );
      sourceDelta =
          others.timeEditSource(target) - others.timeEditSource(bounds.start);
    }
    Caption move(Caption layer, Duration by) =>
        layer.copyWith(start: layer.start + by, end: layer.end + by);
    final next = [
      for (final layer in layers)
        if (layer.groupId != group)
          layer
        else if (onResult && !hasTime && timeMap.plan != null)
          for (final (i, span) in timeMap.timelineSpans(layer).indexed)
            move(
              span.copyWith(
                id: i == 0 ? layer.id : _nextId++,
                outputTime: true,
              ),
              delta,
            )
        else
          move(layer, layer.outputTime ? delta : sourceDelta),
    ];
    if (!Caption.validTimeTrack(next)) {
      for (final member in next) {
        if (!member.isTime || member.groupId != group) continue;
        final other = timeConflict(
          member.start,
          member.end,
          exceptGroup: group,
        );
        if (other != null) {
          onConflict?.call(other);
          break;
        }
      }
      return false;
    }
    if (!_groupFits(next, group)) return false;
    _change(Caption.ordered(next), _current.selection, movingGroup: group);
    return true;
  }

  // Prefer the next adjacent slot. If occupied, use the nearest gap that
  // holds the entire edit, without shortening or shifting any other layer.
  Duration? _duplicateStart(Caption layer) {
    final span = layer.end - layer.start;
    var cursor = Duration.zero;
    Duration? result;
    Duration? distance;
    void consider(Duration until) {
      if (until - cursor < span) return;
      final start = cursor >= layer.end ? cursor : until - span;
      final gap = (start - layer.start).abs();
      if (distance == null || gap <= distance!) {
        result = start;
        distance = gap;
      }
    }

    for (final other in layers.where((l) => l.isTime)) {
      consider(other.start);
      cursor = other.end;
    }
    consider(duration);
    return result;
  }

  void duplicate() {
    final layer = selected;
    if (layer == null) return;
    if (layer.isTime) {
      final start = _duplicateStart(layer);
      if (start == null) return;
      _insert(
        layer.copyWith(
          id: _nextId++,
          start: start,
          end: start + (layer.end - layer.start),
        ),
      );
      return;
    }
    double shift(double n) => n > .94 ? n - .04 : n + .04;
    _insert(
      layer.copyWith(
        id: _nextId++,
        x: layer.isForeground ? shift(layer.x) : layer.x,
        y: layer.isForeground ? shift(layer.y) : layer.y,
      ),
    );
  }

  void remove() {
    final i = _index;
    if (i < 0) return;
    final next = [...layers]..removeAt(i);
    bool sameTrack(Caption? layer) =>
        layer != null &&
        layer.isTime == layers[i].isTime &&
        layer.isEffect == layers[i].isEffect &&
        layer.isSound == layers[i].isSound;
    final above = next.elementAtOrNull(i);
    final below = i > 0 ? next[i - 1] : null;
    final adjacent = sameTrack(above) ? above : below;
    _change(next, sameTrack(adjacent) ? adjacent?.id : null);
  }

  void moveForward() => _move(1);
  void moveBackward() => _move(-1);

  void _move(int direction) {
    if (!_canMove(direction)) return;
    final i = _index;
    final target = i + direction;
    final next = [...layers];
    next.insert(target, next.removeAt(i));
    _change(next, _current.selection);
  }

  void update(Caption layer, {Object? coalesceKey, int? spanIndex}) {
    layer = layer.withPauseAnchor();
    final current = selected;
    if (!ready ||
        current == null ||
        layer.id != current.id ||
        layer == current ||
        layer.isTime != current.isTime ||
        layer.isEffect != current.isEffect ||
        layer.isSound != current.isSound ||
        layer.isSound && !layer.validSound ||
        layer.groupId != current.groupId ||
        layer.groupName != current.groupName ||
        layer.start < Duration.zero ||
        layer.end > (layer.outputTime ? timelineDuration : duration) ||
        layer.end <= layer.start) {
      return;
    }
    if (layer.isEffect &&
        (!_normalized(layer.x) ||
            !_normalized(layer.y) ||
            !_normalized(layer.intensity))) {
      return;
    }
    if (layer.isTime &&
        (!layer.timing!.isValid ||
            !fitsTime(layer.start, layer.end, exceptId: layer.id))) {
      return;
    }
    final next = [...layers]..[_index] = layer;
    // Converting one replay occurrence to output time must not discard the
    // other visible passes, or make a change on one pass affect them all.
    if (!current.outputTime && layer.outputTime) {
      final spans = timeMap.timelineSpans(current);
      final index = spanIndex ?? selectedSpanIndex;
      if (index < 0 || index >= spans.length) return;
      if (spans.length > 1) {
        next.replaceRange(_index, _index + 1, [
          for (final (i, span) in spans.indexed)
            if (i == index)
              layer
            else if (span.start < timelineDuration)
              span
                  .trimTo(
                    span.start,
                    span.end > timelineDuration ? timelineDuration : span.end,
                  )
                  .copyWith(id: _nextId++, outputTime: true),
        ]);
      }
    }
    _change(
      layer.isTime && layer.start != current.start
          ? Caption.ordered(next)
          : next,
      layer.id,
      coalesceKey: coalesceKey,
      resetSpan: layer.outputTime,
    );
  }

  List<Caption> _ripple(
    List<Caption> next,
    ProjectFraming frame, {
    int? movingGroup,
  }) {
    if (!next.any((l) => l.outputTime)) return next;
    final newEdits = next.where((l) => l.isTime).toList();
    if (frame.start == framing.start &&
        frame.end == framing.end &&
        listEquals(layers.where((l) => l.isTime).toList(), newEdits)) {
      return next;
    }
    // Recalculate from the pointer-down snapshot on every drag. An earlier
    // clamp at a short duration must not permanently shorten a layer.
    final original = _gesture?.layers;
    final oldEdits = (original ?? layers).where((l) => l.isTime).toList();
    final ripple = _OutputRipple(
      before: _EditTrack(oldEdits, _gesture?.framing ?? framing),
      after: _EditTrack(newEdits, frame),
      duration: duration,
    );
    final previous = {
      for (final l in original ?? layers)
        if (l.outputTime) l.id: l,
    };
    return List.unmodifiable([
      for (final layer in next)
        if (layer.outputTime &&
            (movingGroup == null || layer.groupId != movingGroup) &&
            previous.containsKey(layer.id))
          ripple.move(original == null ? layer : previous[layer.id]!)
        else
          layer,
    ]);
  }

  void _change(
    List<Caption> next,
    int? id, {
    Object? coalesceKey,
    bool resetSpan = false,
    int? movingGroup,
  }) {
    if (!ready) return;
    final before = _current;
    _current = (
      layers: List.unmodifiable(
        _ripple(next, framing, movingGroup: movingGroup),
      ),
      selection: id,
      spanIndex: resetSpan || id != before.selection ? 0 : before.spanIndex,
      framing: framing,
      sourceMuted: sourceMuted,
    );
    if (_gesture == null) {
      final now = DateTime.now();
      final merge =
          coalesceKey != null &&
          coalesceKey == _coalesce &&
          before.selection == id &&
          _lastEdit != null &&
          now.difference(_lastEdit!) < const Duration(milliseconds: 700);
      _lastEdit = now;
      _coalesce = coalesceKey;
      _commit(before, merge: merge);
    }
    notifyListeners();
  }

  void _commit(_Snapshot before, {bool merge = false}) {
    if (!merge) _undo.add(before);
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
    _scheduleWrite();
  }

  void beginGesture() {
    if (!ready) return;
    _coalesce = null;
    _gesture ??= _current;
  }

  void endGesture() {
    final before = _gesture;
    _gesture = null;
    if (before == null ||
        (before.framing == framing &&
            before.sourceMuted == sourceMuted &&
            listEquals(before.layers, layers))) {
      return;
    }
    _commit(before);
    notifyListeners();
  }

  void cancelGesture() {
    final before = _gesture;
    if (before == null) return;
    _gesture = null;
    _current = before;
    notifyListeners();
  }

  void undo() => _restore(_undo, _redo);
  void redo() => _restore(_redo, _undo);

  void _restore(List<_Snapshot> from, List<_Snapshot> to) {
    endGesture();
    if (from.isEmpty || !ready) return;
    _coalesce = null;
    to.add(_current);
    _current = from.removeLast();
    _scheduleWrite();
    notifyListeners();
  }

  void _remember() {
    final project = CaptionProject(
      projectId: _projectId,
      layers: layers,
      start: framing.start,
      end: framing.end == duration ? null : framing.end,
      crop: framing.crop,
      sourceMuted: sourceMuted,
    );
    _projectId = project.projectId;
    _conflicts.remove(_sourceKey);
    _unsaved[_sourceKey!] = project;
  }

  void _scheduleWrite() {
    _remember();
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _save);
  }

  /// Serialize writes across clip changes. A failed snapshot stays in memory
  /// for a retry, and can be restored even before its disk write succeeds.
  Future<void> _save() {
    _debounce?.cancel();
    if (_unsaved.isEmpty) return _writes;
    final pending = Map.of(_unsaved);
    return _writes = _writes.then((_) async {
      for (final MapEntry(:key, value: project) in pending.entries) {
        if (!identical(_unsaved[key], project)) continue;
        _conflicts.remove(key);
        try {
          await _store.writeProject(key, project);
          if (identical(_unsaved[key], project)) _unsaved.remove(key);
        } catch (error) {
          if (error is ProjectConflictException &&
              identical(_unsaved[key], project)) {
            _conflicts.add(key);
          }
          if (!_disposed) onFailure?.call(error);
        }
      }
    });
  }

  Future<void> flush() {
    endGesture();
    return _save();
  }

  /// Used only when the user confirms closing with conflicting local edits.
  void discardConflicts(Set<ClipFileKey> keys) {
    for (final key in keys) {
      if (_conflicts.remove(key)) _unsaved.remove(key);
    }
  }

  @override
  void dispose() {
    _generation++;
    _disposed = true;
    _gesture = null;
    unawaited(_save());
    super.dispose();
  }
}
