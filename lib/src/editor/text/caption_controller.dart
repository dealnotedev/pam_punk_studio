import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../../catalog/clip_file_key.dart';
import '../../export/encoding_plan.dart';
import '../../media/time_plan.dart';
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
  // Trying values on one time edit must be lossless. Each change ripples
  // from the state before the first one while nothing else has changed.
  _Snapshot? _trial;
  int? _trialEdit;
  List<Caption>? _trialResult;
  Object? _coalesce;
  DateTime? _lastEdit;
  int _nextId = 1;
  int _nextGroupId = 1;
  int? _headerGroup;
  Set<int> _checked = const {};
  List<Caption>? _checkedLayers;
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

  /// The whole group is selected through its header row or bar, not one
  /// of its members. Delete and Duplicate then act on every member.
  bool get groupSelected {
    final group = _headerGroup;
    return group != null && selected?.groupId == group;
  }

  /// Ungrouped layers ticked for grouping or a new preset. This is view
  /// state outside the history. Layers that leave or join a group drop out.
  Set<int> get checked {
    if (_checked.isNotEmpty && !identical(_checkedLayers, layers)) {
      _checkedLayers = layers;
      final remaining = {
        for (final layer in layers)
          if (layer.groupId == null && _checked.contains(layer.id)) layer.id,
      };
      if (remaining.length != _checked.length) {
        _checked = Set.unmodifiable(remaining);
      }
    }
    return _checked;
  }

  void toggleChecked(int id) {
    final current = checked;
    if (!ready ||
        !current.contains(id) &&
            !layers.any((l) => l.id == id && l.groupId == null)) {
      return;
    }
    _checked = Set.unmodifiable(
      current.contains(id) ? ({...current}..remove(id)) : {...current, id},
    );
    _checkedLayers = layers;
    notifyListeners();
  }

  void clearChecked() {
    if (_checked.isEmpty) return;
    _checked = const {};
    notifyListeners();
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

  bool get canDuplicateGroup => _groupCopy() != null;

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
    _headerGroup = null;
    _checked = const {};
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

  void select(int? id, {int? spanIndex}) =>
      _select(id, spanIndex: spanIndex, group: null);

  /// Select a group through its leading member [id].
  void selectGroup(int id) {
    final group = layers.where((l) => l.id == id).firstOrNull?.groupId;
    if (group != null) _select(id, group: group);
  }

  void _select(int? id, {int? spanIndex, required int? group}) {
    final same = _current.selection == id && groupSelected == (group != null);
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
    _headerGroup = group;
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

  /// Steps with the same [coalesceKey] in quick succession, such as a held
  /// arrow key on a trim handle, share one undo entry.
  void setFraming({
    required Duration start,
    required Duration end,
    required VideoCrop? crop,
    Object? coalesceKey,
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
    _updateRecording(next, sourceMuted: sourceMuted, coalesceKey: coalesceKey);
  }

  void _updateRecording(
    ProjectFraming frame, {
    required bool sourceMuted,
    Object? coalesceKey,
  }) {
    final before = _current;
    _current = (
      layers: _ripple(layers, frame),
      selection: before.selection,
      spanIndex: before.spanIndex,
      framing: frame,
      sourceMuted: sourceMuted,
    );
    if (_gesture == null) {
      _commit(before, merge: _coalesces(coalesceKey));
    } else {
      _coalesce = null;
    }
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

  /// One preview frame. A playhead parked on the last frame of an edit or
  /// of the cut counts as being at its end.
  Duration get framePeriod => Duration(
    microseconds:
        (Duration.microsecondsPerSecond / (_video?.samplingFrameRate ?? 30))
            .ceil(),
  );

  /// Use the exact result cursor, even if the decoder is displaying an
  /// earlier frame. Shorten the edit to fit the free footage ahead. At the
  /// end of the cut, fit the edit into the free footage before the end.
  ({Duration start, Duration end}) timeInsertionRange(
    TimeKind kind,
    Duration position,
  ) {
    final map = timeMap;
    final last = stepTimelineFrame(map.end, frameRate, -1);
    Duration at;
    if (map.timelineEnd - position <= framePeriod) {
      at = kind == TimeKind.pause ? last : map.end - kind.duration;
      for (final layer in layers) {
        if (layer.isTime && layer.start < map.end && layer.end > at) {
          at = layer.end;
        }
      }
      if (at >= map.end) at = last;
    } else {
      at = map.timeInsertionSource(position, frame: framePeriod);
    }
    final start = at < map.start ? map.start : at;
    var end = start + kind.duration;
    if (end > map.end) end = map.end;
    for (final layer in layers) {
      if (layer.isTime && layer.start > start && layer.start < end) {
        end = layer.start;
      }
    }
    // A sliver of a few frames looks as if nothing was added. With less room
    // ahead than that, end the edit at the boundary and let it reach back
    // toward the previous edit instead.
    const usable = Duration(milliseconds: 250);
    if (kind == TimeKind.pause ||
        end - start >= usable ||
        end - start >= kind.duration) {
      return (start: start, end: end);
    }
    var floor = map.start;
    for (final layer in layers) {
      if (layer.isTime && layer.end <= start && layer.end > floor) {
        floor = layer.end;
      }
    }
    final earlier = end - kind.duration;
    return (start: earlier > floor ? earlier : floor, end: end);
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
    _change(
      _keepPlayback([
        for (final layer in layers)
          if (members.contains(layer.id))
            layer.copyWith(groupId: group, groupName: label)
          else
            layer,
      ]),
      selection,
    );
    return true;
  }

  /// Adds ungrouped layers to an existing group in one undo step. Every
  /// layer keeps playing where it did.
  bool addToGroup(Set<int> ids, int group) {
    final name = layers
        .where((layer) => layer.groupId == group)
        .firstOrNull
        ?.groupName;
    if (!ready || ids.isEmpty || name == null) return false;
    final members = {
      for (final layer in layers)
        if (layer.groupId == null && ids.contains(layer.id)) layer.id,
    };
    if (members.length != ids.length) return false;
    endGesture();
    _change(
      _keepPlayback([
        for (final layer in layers)
          if (members.contains(layer.id))
            layer.copyWith(groupId: group, groupName: name)
          else
            layer,
      ]),
      _current.selection ?? members.first,
    );
    return true;
  }

  /// Takes one layer out of its group in one undo step and keeps it
  /// selected. A group needs two members, so taking out the second to last
  /// member ungroups the last one too. Every layer keeps playing where it did.
  bool removeFromGroup(int id) {
    final group = layers.where((layer) => layer.id == id).firstOrNull?.groupId;
    if (!ready || group == null) return false;
    final rest = layers.where((l) => l.groupId == group && l.id != id).length;
    endGesture();
    _change(
      _keepPlayback([
        for (final layer in layers)
          if (layer.id == id || rest < 2 && layer.groupId == group)
            layer.copyWith(clearGroup: true)
          else
            layer,
      ]),
      id,
    );
    return true;
  }

  /// A footage layer in a group with a time edit spreads over the whole
  /// reaction, while any other footage layer follows each play. When group
  /// membership changes, keep what plays: a layer whose timing would change
  /// moves onto the video clock where it is seen now, one layer per play.
  List<Caption> _keepPlayback(List<Caption> next) {
    final before = timeMap;
    if (before.plan == null) return next;
    final after = TimeMap(layers: next, start: framing.start, end: framing.end);
    final previous = {for (final layer in layers) layer.id: layer};
    bool moves(Caption old, Caption layer) =>
        _playsElsewhere(before, after, old, layer);
    // A member on footage the cut removed from its reaction is not seen.
    // It must not start to show when it leaves the group, so turn it off.
    bool appears(Caption old, Caption layer) =>
        !layer.bypassed &&
        !layer.muted &&
        before.project([old]).isEmpty &&
        after.project([layer]).isNotEmpty;

    // A sound plays its full length from its first frame, which can run past
    // the end of the video. Only the part up to the end is heard.
    final limit = timelineDuration;
    Caption heard(Caption span) =>
        span.end > limit ? span.trimTo(span.start, limit) : span;
    return [
      for (final layer in next)
        if (previous[layer.id] case final old?
            when !layer.isTime && !layer.outputTime && moves(old, layer))
          for (final (i, span) in before.timelineSpans(old).indexed)
            heard(span).copyWith(
              id: i == 0 ? layer.id : _nextId++,
              outputTime: true,
              groupId: layer.groupId,
              groupName: layer.groupName,
              clearGroup: layer.groupId == null,
            )
        else if (previous[layer.id] case final old?
            when !layer.isTime && !layer.outputTime && appears(old, layer))
          layer.isSound
              ? layer.copyWith(muted: true)
              : layer.copyWith(bypassed: true)
        else
          layer,
    ];
  }

  static bool _playsElsewhere(
    TimeMap before,
    TimeMap after,
    Caption old,
    Caption layer,
  ) {
    final seen = before.project([old]);
    final heard = after.project([layer]);
    return seen.isNotEmpty &&
        (seen.length != heard.length ||
            seen.indexed.any(
              (part) =>
                  part.$2.start != heard[part.$1].start ||
                  part.$2.end != heard[part.$1].end,
            ));
  }

  /// How many older footage layers among [ids] show once per play of a
  /// Replay, Boomerang or Stutter and would become one layer per play by
  /// joining [group], or a new group when it is null. Each play then
  /// changes on its own.
  int groupingSplits(Set<int> ids, {int? group}) {
    final before = timeMap;
    if (!ready || before.plan == null) return 0;
    final id = group ?? _nextGroupId;
    final next = [
      for (final layer in layers)
        if (ids.contains(layer.id) && layer.groupId == null)
          layer.copyWith(groupId: id)
        else
          layer,
    ];
    final after = TimeMap(layers: next, start: framing.start, end: framing.end);
    var count = 0;
    for (final (i, layer) in next.indexed) {
      final old = layers[i];
      if (layer.groupId == old.groupId || layer.isTime || layer.outputTime) {
        continue;
      }
      if (before.timelineSpans(old).length > 1 &&
          _playsElsewhere(before, after, old, layer)) {
        count++;
      }
    }
    return count;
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

  /// The video looks and sounds the same after ungrouping.
  void ungroup() {
    final group = selected?.groupId;
    if (group == null) return;
    _change(
      _keepPlayback([
        for (final layer in layers)
          layer.groupId == group ? layer.copyWith(clearGroup: true) : layer,
      ]),
      _current.selection,
    );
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

  /// How far the time edits of a group can move before one of them would
  /// touch a time edit outside the group or leave the recording.
  ({Duration min, Duration max, Caption? before, Caption? after}) _groupRoom(
    int group,
  ) {
    Duration? min, max;
    Caption? before, after;
    for (final member in layers) {
      if (!member.isTime || member.groupId != group) continue;
      if (min == null || -member.start > min) {
        min = -member.start;
        before = null;
      }
      if (max == null || duration - member.end < max) {
        max = duration - member.end;
        after = null;
      }
      for (final other in layers) {
        if (!other.isTime || other.groupId == group) continue;
        if (other.end <= member.start && other.end - member.start > min!) {
          min = other.end - member.start;
          before = other;
        }
        if (other.start >= member.end && other.start - member.end < max!) {
          max = other.start - member.end;
          after = other;
        }
      }
    }
    return (
      min: min ?? Duration.zero,
      max: max ?? Duration.zero,
      before: before,
      after: after,
    );
  }

  /// [stopAtEdits] stops a group with time edits flush against the nearest
  /// time edit outside it, like a single time edit, and reports that edit
  /// through [onConflict]. Without it an overlapping position is rejected.
  bool moveGroup(
    Duration start, {
    bool timeline = false,
    bool stopAtEdits = false,
    ValueChanged<Caption>? onConflict,
    Object? coalesceKey,
  }) {
    final group = selected?.groupId;
    if (group == null) return false;
    final members = selectedGroup;
    final onResult = timeline || members.any((l) => l.outputTime);
    final bounds = _groupBounds(timeline: onResult)!;
    final limit = onResult ? timelineDuration : duration;
    final latest = limit - (bounds.end - bounds.start);
    var target = clampTimelinePosition(start, Duration.zero, latest);
    var delta = target - bounds.start;
    if (delta == Duration.zero) return true;
    final hasTime = members.any((l) => l.isTime);
    // A time edit cannot be used to invert its own new position: moving
    // through its pause would otherwise keep mapping back to the same frame.
    var sourceDelta = delta;
    if (hasTime) {
      final others = TimeMap(
        layers: layers.where((layer) => layer.groupId != group).toList(),
        start: framing.start,
        end: framing.end,
      );
      final origin = onResult
          ? others.timeEditSource(bounds.start)
          : bounds.start;
      if (onResult) sourceDelta = others.timeEditSource(target) - origin;
      final room = stopAtEdits ? _groupRoom(group) : null;
      if (room != null && (sourceDelta < room.min || sourceDelta > room.max)) {
        final early = sourceDelta < room.min;
        sourceDelta = early ? room.min : room.max;
        target = onResult
            ? others.timelinePosition(origin + sourceDelta)
            : bounds.start + sourceDelta;
        delta = target - bounds.start;
        if (early ? room.before : room.after case final other?) {
          onConflict?.call(other);
        }
        if (sourceDelta == Duration.zero) return true;
      }
    }
    // Older members that appear once per play of a Replay, Boomerang or
    // Stutter stay on the recording clock. Converting each play into its own
    // layer would make the moved group play the reaction several times.
    final repeated =
        onResult &&
        !hasTime &&
        members.any(
          (l) => !l.outputTime && timeMap.timelineSpans(l).length > 1,
        );
    if (repeated) sourceDelta = _repeatedGroupShift(members, delta);
    Caption move(Caption layer, Duration by) =>
        layer.copyWith(start: layer.start + by, end: layer.end + by);
    final next = [
      for (final layer in layers)
        if (layer.groupId != group)
          layer
        else if (onResult && !hasTime && !repeated && timeMap.plan != null)
          move(
            timeMap.timelineSpans(layer).single.copyWith(outputTime: true),
            delta,
          )
        else
          move(layer, layer.outputTime ? delta : sourceDelta),
    ];
    if (listEquals(next, layers)) return true;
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
    _change(
      Caption.ordered(next),
      _current.selection,
      coalesceKey: coalesceKey,
      movingGroup: group,
    );
    return true;
  }

  /// The recording shift that moves the first appearance of a group's
  /// footage members by [delta] on the timeline, as closely as the plays
  /// allow. The first appearance cannot start inside a later play.
  Duration _repeatedGroupShift(List<Caption> members, Duration delta) {
    final map = timeMap;
    final footage = members.where((l) => !l.outputTime).toList();
    Duration first(Duration by) => footage
        .map(
          (l) => map
              .timelineSpans(l.copyWith(start: l.start + by, end: l.end + by))
              .first
              .start,
        )
        .reduce((a, b) => a < b ? a : b);
    return _solve(
      first(Duration.zero) + delta,
      -footage.map((l) => l.start).reduce((a, b) => a < b ? a : b),
      duration - footage.map((l) => l.end).reduce((a, b) => a > b ? a : b),
      first,
    );
  }

  /// The value in [low]–[high] whose [edge] is closest to [target]. The edge
  /// of a projected bar grows with its recording position.
  static Duration _solve(
    Duration target,
    Duration low,
    Duration high,
    Duration Function(Duration) edge,
  ) {
    var from = low.inMicroseconds;
    var to = high.inMicroseconds;
    if (to <= from) return low;
    while (from < to) {
      final middle = from + (to - from) ~/ 2;
      if (edge(Duration(microseconds: middle)) < target) {
        from = middle + 1;
      } else {
        to = middle;
      }
    }
    final found = Duration(microseconds: from);
    if (from > low.inMicroseconds) {
      final before = Duration(microseconds: from - 1);
      if ((target - edge(before)).abs() < (edge(found) - target).abs()) {
        return before;
      }
    }
    return found;
  }

  /// A copy of a time edit goes into the cut when there is room, and only
  /// otherwise into the excluded footage, where it has no effect.
  Duration? _duplicateStart(Caption layer) =>
      _freeSlot(layer, framing.start, framing.end) ??
      _freeSlot(layer, Duration.zero, duration);

  // Prefer the next adjacent slot. If occupied, use the nearest gap that
  // holds the entire edit, without shortening or shifting any other layer.
  Duration? _freeSlot(Caption layer, Duration from, Duration to) {
    final span = layer.end - layer.start;
    var cursor = from;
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
      if (other.end <= from || other.start >= to) continue;
      consider(other.start);
      if (other.end > cursor) cursor = other.end;
    }
    consider(to);
    return result;
  }

  /// A copy of [layer] right after it, or else right before it. It stays
  /// inside the cut if the layer is inside it. Null when there is no room.
  Caption? _besideCopy(Caption layer) {
    final length = layer.end - layer.start;
    final cutEnd = layer.outputTime ? timeMap.timelineEnd : framing.end;
    final limit = layer.outputTime ? timelineDuration : duration;
    final after = (start: layer.end, end: layer.end + length);
    final before = (start: layer.start - length, end: layer.start);
    bool within(
      ({Duration start, Duration end}) slot,
      Duration low,
      Duration high,
    ) => slot.start >= low && slot.end <= high;
    final inside = within(
      (start: layer.start, end: layer.end),
      framing.start,
      cutEnd,
    );
    final slot = [
      for (final slot in [after, before])
        if (within(slot, framing.start, cutEnd)) slot,
      if (!inside)
        for (final slot in [after, before])
          if (within(slot, Duration.zero, limit)) slot,
    ].firstOrNull;
    return slot == null
        ? null
        : layer.copyWith(start: slot.start, end: slot.end);
  }

  /// Adds a copy of the selected layer, selects it and returns it. A copy of
  /// a sound or an effect goes next to the original, because on top of it
  /// it would play twice as loud or twice as strong.
  Caption? duplicate() {
    final layer = selected;
    if (layer == null || !ready) return null;
    final Caption copy;
    if (layer.isTime) {
      final start = _duplicateStart(layer);
      if (start == null) return null;
      copy = layer.copyWith(
        id: _nextId++,
        start: start,
        end: start + (layer.end - layer.start),
      );
    } else if (!layer.isForeground) {
      copy = (_besideCopy(layer) ?? layer).copyWith(id: _nextId++);
    } else {
      double shift(double n) => n > .94 ? n - .04 : n + .04;
      copy = layer.copyWith(
        id: _nextId++,
        x: shift(layer.x),
        y: shift(layer.y),
      );
    }
    _insert(copy);
    return copy;
  }

  /// Copy every member into a new group right after the original, or just
  /// before it when there is no room after it. Without room on either side,
  /// a group of text and stickers shares the moment, moved aside. A sound or
  /// an effect on top of the original would play twice as loud or strong.
  List<Caption>? _groupCopy() {
    final group = selected?.groupId;
    if (!ready || group == null) return null;
    final members = selectedGroup;
    final edits = members.where((l) => l.isTime);
    final first = edits.isEmpty
        ? null
        : edits.reduce((a, b) => a.start <= b.start ? a : b);
    final visible = _groupBounds(timeline: true)!;
    final length = visible.end - visible.start;
    var source = length;
    if (first != null) {
      final recorded = members.where((l) => !l.outputTime);
      source =
          recorded.map((l) => l.end).reduce((a, b) => a > b ? a : b) -
          recorded.map((l) => l.start).reduce((a, b) => a < b ? a : b);
    }
    for (final direction in [1, -1]) {
      Caption place(int i, Duration by) => members[i].copyWith(
        id: _nextId + i,
        groupId: _nextGroupId,
        start: members[i].start + by,
        end: members[i].end + by,
      );
      var copy = [
        for (final (i, layer) in members.indexed)
          place(i, (layer.outputTime ? length : source) * direction),
      ];
      var next = [...layers, ...copy];
      if (!Caption.validTimeTrack(next)) continue;
      if (first != null) {
        // Members on the video clock keep their distance to the copied time
        // section, wherever the copy lands on the video.
        final after = TimeMap(
          layers: next,
          start: framing.start,
          end: framing.end,
        );
        final shift =
            after.timelinePosition(first.start + source * direction) -
            timeMap.timelinePosition(first.start);
        copy = [
          for (final (i, layer) in copy.indexed)
            layer.outputTime ? place(i, shift) : layer,
        ];
        next = [...layers, ...copy];
      }
      if (copy.every((l) => l.start >= Duration.zero) &&
          _groupFits(next, _nextGroupId)) {
        return copy;
      }
    }
    if (first != null || !members.every((l) => l.isForeground)) return null;
    double shift(double n) => n > .94 ? n - .04 : n + .04;
    return [
      for (final (i, layer) in members.indexed)
        layer.copyWith(
          id: _nextId + i,
          groupId: _nextGroupId,
          x: shift(layer.x),
          y: shift(layer.y),
        ),
    ];
  }

  /// Duplicate the selected layer's group as one step and select the copy.
  bool duplicateGroup() {
    final copy = _groupCopy();
    if (copy == null) return false;
    endGesture();
    final group = _nextGroupId++;
    _nextId += copy.length;
    _headerGroup = group;
    final leader = copy.reduce((a, b) => a.start <= b.start ? a : b);
    _change(Caption.ordered([...layers, ...copy]), leader.id);
    return true;
  }

  /// Nothing stays selected, so a second click on Delete cannot remove a
  /// layer the user never chose. A group left with one member dissolves.
  void remove() {
    final i = _index;
    if (i < 0) return;
    final removed = layers[i];
    final next = [...layers]..removeAt(i);
    final group = removed.groupId;
    final rest = next.where((l) => l.groupId == group).toList();
    if (group != null && rest.length == 1) {
      // A lone member never owns a time section, so it keeps its timing.
      next[next.indexOf(rest.single)] = rest.single.copyWith(clearGroup: true);
    }
    _change(next, null);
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
    // An output-time copy of a footage layer is the bar edited on the
    // timeline. Store it on the video clock, unless the layer must keep
    // following the recording. Then map the edited bar back to it.
    if (!current.outputTime && layer.outputTime && !layer.isTime) {
      // Measure a drag from where it started, like the bar itself.
      final base =
          _gesture?.layers
              .where((l) => l.id == current.id && !l.outputTime)
              .firstOrNull ??
          current;
      if (_keepsRecordingClock(base)) {
        final mapped = _recordingEdit(
          base,
          layer,
          spanIndex ?? selectedSpanIndex,
        );
        if (mapped == null || mapped == current) return;
        layer = mapped;
      }
    }
    final origin = layer.isTime ? _timeTrial(layer.id) : null;
    final next = [...layers]..[_index] = layer;
    _change(
      layer.isTime && layer.start != current.start
          ? Caption.ordered(next)
          : next,
      layer.id,
      coalesceKey: coalesceKey,
      resetSpan: layer.outputTime,
      rippleFrom: origin,
    );
  }

  /// Hold, repeat and speed choices, switches and fields have no gesture.
  /// Going back to an earlier value restores the layers it rippled away.
  _Snapshot _timeTrial(int id) {
    if (_trialEdit != id ||
        !identical(_trialResult, layers) ||
        _trial?.framing != framing) {
      _trial = _gesture ?? _current;
      _trialEdit = id;
    }
    return _trial!;
  }

  /// A member of a Fun preset with a time edit follows the timing of the
  /// whole reaction. An older footage layer inside a Replay, Boomerang or
  /// Stutter appears once per play. Both stay one layer on the recording
  /// clock, so editing one appearance changes all of them.
  bool _keepsRecordingClock(Caption layer) {
    if (layer.isTime || layer.outputTime) return false;
    final group = layer.groupId;
    return group != null &&
            layers.any((other) => other.groupId == group && other.isTime) ||
        timeMap.timelineSpans(layer).length > 1;
  }

  /// The recording interval of [layer] whose bar [index] lands on the
  /// timeline interval of [edited]. The rest of [edited] is kept.
  Caption? _recordingEdit(Caption layer, Caption edited, int index) {
    final map = timeMap;
    final spans = map.timelineSpans(layer);
    // Like timelineSpan, fall back to the first play after the plays changed.
    final span = spans.elementAtOrNull(index) ?? spans.first;
    final length = layer.end - layer.start;
    final moved =
        edited.start != span.start &&
        edited.end - edited.start == span.end - span.start;
    var start = layer.start;
    var end = layer.end;
    if (spans.length == 1) {
      // A preset spreads its members over the whole edit. Find the
      // recording position whose bar edge lands on the requested time.
      Duration bar(Duration from, Duration to, {bool right = false}) {
        final at = map.timelineSpans(layer.copyWith(start: from, end: to));
        return right ? at.first.end : at.first.start;
      }

      const tick = Duration(microseconds: 1);
      if (moved) {
        start = _solve(
          edited.start,
          Duration.zero,
          duration - length,
          (x) => bar(x, x + length),
        );
        end = start + length;
      } else {
        if (edited.start != span.start) {
          start = _solve(
            edited.start,
            Duration.zero,
            end - tick,
            (x) => bar(x, end),
          );
        }
        if (edited.end != span.end && !layer.isSound) {
          end = _solve(
            edited.end,
            start + tick,
            duration,
            (x) => bar(start, x, right: true),
          );
        }
      }
    } else {
      // Map the change through the play that holds the edited edge. A
      // backward play shows the end of the interval first.
      final passes = map.plan!.passes;
      TimePass passAt(Duration position, {required bool right}) {
        final at = position - map.start;
        return passes.firstWhere(
          (p) => right ? at <= p.end : at < p.end,
          orElse: () => passes.last,
        );
      }

      Duration source(TimePass pass, Duration position) {
        if (position < map.start) return position;
        if (position >= map.timelineEnd) {
          return map.end + (position - map.timelineEnd);
        }
        final at = position - map.start;
        if (pass.freeze || pass.input <= Duration.zero) {
          return map.start + pass.from + (at - pass.start);
        }
        return map.start + pass.sourceAt(at);
      }

      ({Duration by, TimePass pass}) shift(
        Duration from,
        Duration to, {
        bool right = false,
      }) {
        final pass = passAt(from, right: right);
        return (by: source(pass, to) - source(pass, from), pass: pass);
      }

      if (moved) {
        final (:by, :pass) = shift(span.start, edited.start);
        // Keep the layer inside the play it was dragged in, and inside the
        // recording.
        var low = -start;
        var high = duration - end;
        if (!pass.freeze && pass.input > Duration.zero) {
          const tick = Duration(milliseconds: 1);
          final from = map.start + pass.from - end + tick;
          final to = map.start + pass.to - start - tick;
          if (from > low) low = from;
          if (to < high) high = to;
        }
        final offset = high < low
            ? Duration.zero
            : clampTimelinePosition(by, low, high);
        start += offset;
        end += offset;
      } else {
        if (edited.start != span.start) {
          final (:by, :pass) = shift(span.start, edited.start);
          if (pass.reverse) {
            end += by;
          } else {
            start += by;
          }
        }
        if (edited.end != span.end && !layer.isSound) {
          final (:by, :pass) = shift(span.end, edited.end, right: true);
          if (pass.reverse) {
            start += by;
          } else {
            end += by;
          }
        }
      }
    }
    if (layer.isSound) end = start + (edited.end - edited.start);
    final result = edited.copyWith(start: start, end: end, outputTime: false);
    if (start.isNegative ||
        end > duration ||
        end <= start ||
        layer.isSound && !result.validSound) {
      return null;
    }
    return result;
  }

  List<Caption> _ripple(
    List<Caption> next,
    ProjectFraming frame, {
    int? movingGroup,
    _Snapshot? from,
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
    final origin = from ?? _gesture;
    final original = origin?.layers;
    final oldEdits = (original ?? layers).where((l) => l.isTime).toList();
    final ripple = _OutputRipple(
      before: _EditTrack(oldEdits, origin?.framing ?? framing),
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
    _Snapshot? rippleFrom,
  }) {
    if (!ready) return;
    final before = _current;
    _current = (
      layers: List.unmodifiable(
        _ripple(next, framing, movingGroup: movingGroup, from: rippleFrom),
      ),
      selection: id,
      spanIndex: resetSpan || id != before.selection ? 0 : before.spanIndex,
      framing: framing,
      sourceMuted: sourceMuted,
    );
    if (rippleFrom != null) _trialResult = layers;
    // Undo after deleting a group brings back the group selection.
    if (id != null && selected?.groupId != _headerGroup) _headerGroup = null;
    if (_gesture == null) {
      _commit(before, merge: _coalesces(coalesceKey) && before.selection == id);
    }
    notifyListeners();
  }

  /// Quick repeats of one keyboard step share an undo entry.
  bool _coalesces(Object? key) {
    final now = DateTime.now();
    final merge =
        key != null &&
        key == _coalesce &&
        _lastEdit != null &&
        now.difference(_lastEdit!) < const Duration(milliseconds: 700);
    _lastEdit = now;
    _coalesce = key;
    return merge;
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
