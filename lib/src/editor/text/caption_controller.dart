import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../../catalog/clip_file_key.dart';
import '../../export/encoding_plan.dart';
import '../../media/frame_grid.dart';
import '../../media/time_plan.dart';
import '../../media/video_engine.dart';
import '../effects/effect_kind.dart';
import '../fun/fun_library.dart';
import '../fun/fun_preset.dart';
import '../sounds/sound_source.dart';
import '../time/time_edit.dart';
import '../time/time_map.dart';
import '../timeline_position.dart';
import 'caption.dart';
import 'caption_store.dart';

part 'output_ripple.dart';
part 'pause_roll.dart';

typedef ProjectFraming = ({Duration start, Duration end, VideoCrop? crop});

typedef _GroupMove = ({
  List<Caption> layers,
  Map<(int, int), Duration>? offsets,
});

/// The selected layer [id], the play of it that was picked as [span], and
/// whether its whole [group] was picked through the group header.
typedef LayerSelection = ({int? id, int span, bool group});

const LayerSelection _noSelection = (id: null, span: 0, group: false);

/// Successive values ripple from the first value of the edit. Keep only
/// the inputs to that calculation, never a chain of history entries.
typedef _RippleBase = ({List<Caption> layers, TimeMap map});
typedef _TimeTrial = ({int id, _RippleBase origin});

/// Cancel, Undo and Redo restore both the project and the information
/// needed to continue editing the same occurrence of a layer.
final class _Snapshot {
  _Snapshot({
    required this.layers,
    required this.map,
    this.selection = _noSelection,
    this.crop,
    this.sourceMuted = false,
    this.trial,
    this.beepOffsets = const {},
  });

  factory _Snapshot.empty(VideoInfo? video) => _Snapshot(
    layers: const [],
    map: TimeMap(
      layers: const [],
      start: Duration.zero,
      end: video?.duration ?? Duration.zero,
      sourceFrame: video?.sourceFrame ?? framePeriod(previewFrameRate(null)),
    ),
  );

  final List<Caption> layers;
  final TimeMap map;
  final LayerSelection selection;
  final VideoCrop? crop;
  final bool sourceMuted;
  final _TimeTrial? trial;
  final Map<(int, int), Duration> beepOffsets;

  late final index = layers.indexWhere((l) => l.id == selection.id);
  Caption? get selected => index < 0 ? null : layers[index];

  // Preserve the requested play across a temporary trim. All consumers,
  // including keyboard focus, use the first bar while that play is gone.
  late final LayerSelection visibleSelection = _visibleSelection();

  LayerSelection _visibleSelection() {
    final layer = selected;
    if (layer == null) return _noSelection;
    if (selection.span == 0 ||
        selection.span < map.timelineSpans(layer).length) {
      return selection;
    }
    return (id: layer.id, span: 0, group: selection.group);
  }

  ProjectFraming get framing => (start: map.start, end: map.end, crop: crop);
  _RippleBase get timeline => (layers: layers, map: map);

  _Snapshot select(LayerSelection value) => _Snapshot(
    layers: layers,
    map: map,
    selection: value,
    crop: crop,
    sourceMuted: sourceMuted,
    trial: trial,
    beepOffsets: beepOffsets,
  );
}

/// Only these operations need special handling for independent layers
/// or the selection. A pause roll and a time trial are mutually exclusive.
enum _LayerChange { ordinary, adjustTime, rollPause, moveGroup, duplicateGroup }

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

/// An edit produced a project that the reader would refuse. It is not
/// saved, so the last readable version stays in memory and on disk.
final class UnreadableEditFailure implements Exception {
  const UnreadableEditFailure(this.cause);
  final FormatException cause;

  @override
  String toString() => 'Did not save an unreadable project: $cause';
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
  _Snapshot _current = _Snapshot.empty(null);
  String? _projectId;
  _Snapshot? _gesture;
  ({Object key, DateTime at})? _coalesce;
  int _nextId = 1;
  int _nextGroupId = 1;
  int _revision = 0;
  Set<int> _checked = const {};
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
  bool hasUnsavedEdits(ClipFileKey key) =>
      _unsaved.containsKey(key) ||
      (_sourceKey == key &&
          (_unreadable || _gesture != null && _gesture != _current));
  bool get dirty =>
      _unsaved.isNotEmpty || _gesture != null && _gesture != _current;

  /// The latest changes are not saved, because the project would not open
  /// again with them. Leaving the clip keeps its last saved version. Undo
  /// goes back to a version that saves.
  bool get unreadableChanges => _unreadable;
  bool _unreadable = false;
  ProjectFraming get framing => _current.framing;
  bool get sourceMuted => _current.sourceMuted;
  Duration get duration => _video?.duration ?? Duration.zero;
  TimeMap get timeMap => _current.map;
  Duration get sourceFrame => timeMap.sourceFrame;
  Duration get timelineDuration => timeMap.timelineDuration(duration);

  double? get frameRate => _video?.averageFrameRate;
  List<Caption> get layers => _current.layers;
  Set<String> get historySoundIds => {
    for (final snapshot in [_current, ..._undo, ..._redo, ?_gesture])
      for (final layer in snapshot.layers) ?layer.soundId,
  };
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  bool get gestureActive => _gesture != null;

  /// Changes whenever the history moves: on every edit, Undo and Redo, when
  /// a clip opens or closes, and when a cancelled gesture puts layers back.
  /// An action offered for one change, such as Undo in a message, is stale
  /// once it changes, even if the layers themselves did not change.
  int get historyRevision => _revision;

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

  LayerSelection get selection => _current.visibleSelection;
  int get _index => _current.index;
  Caption? get selected => _current.selected;

  Caption timelineSpan(Caption layer) {
    final spans = timeMap.timelineSpans(layer);
    return layer.id == selection.id
        ? spans.elementAtOrNull(selection.span) ?? spans.first
        : spans.first;
  }

  /// Keep a playhead already in the selection. A handle that is about
  /// to seek its own edge takes priority over the selection seek.
  Duration? selectionPosition(Duration playhead) {
    final layer = selected;
    if (layer == null || timelineSeekPending) return null;
    if (!groupSelected) return timelineSpan(layer).selectionPosition(playhead);
    final (:start, :end) = timelineGroupBounds!;
    return playhead >= start && playhead < end ? playhead : start;
  }

  /// The whole group is selected through its header row or bar, not one
  /// of its members. Delete and Duplicate then act on every member.
  bool get groupSelected => selection.group;

  /// Ungrouped layers ticked for grouping or a new preset. This is view
  /// state outside the history. Layers that leave or join a group drop out.
  Set<int> get checked => _checked;

  // Membership changes can be undone before the UI reads the new layers.
  // Remove ineligible checks as part of installing the snapshot.
  void _install(_Snapshot next) {
    if (_checked.isNotEmpty && !identical(layers, next.layers)) {
      final remaining = {
        for (final layer in next.layers)
          if (layer.groupId == null && _checked.contains(layer.id)) layer.id,
      };
      if (remaining.length != _checked.length) {
        _checked = Set.unmodifiable(remaining);
      }
    }
    _current = next;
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
    notifyListeners();
  }

  void clearChecked() {
    if (_checked.isEmpty) return;
    _checked = const {};
    notifyListeners();
  }

  Iterable<Caption> _groupMembers(int? id) {
    if (id == null) return const [];
    return layers.where((layer) => layer.groupId == id);
  }

  List<Caption> get selectedGroup => _orderedGroup(selected?.groupId);

  List<Caption> _orderedGroup(int? id) =>
      _groupMembers(id).toList()..sort((a, b) {
        final order = a.start.compareTo(b.start);
        return order == 0 ? a.id.compareTo(b.id) : order;
      });

  /// A group of recording layers can move in recording time. A mixed group
  /// only has a common range on the timeline.
  ({Duration start, Duration end})? get groupBounds =>
      _groupBounds(_groupMembers(selected?.groupId), timeline: false);

  /// Every play of every member, even when just one member is selected.
  ({Duration start, Duration end})? get timelineGroupBounds =>
      _groupBounds(_groupMembers(selected?.groupId), timeline: true);

  /// The selected bar. The Fun inspector previews the whole group even
  /// when it is open through a member.
  ({Duration start, Duration end})? selectionBounds({bool? group}) {
    final layer = selected;
    if (layer == null) return null;
    if ((group ?? groupSelected) && layer.groupId != null) {
      return timelineGroupBounds;
    }
    final bar = timelineSpan(layer);
    return (start: bar.start, end: bar.end);
  }

  ({Duration start, Duration end})? _groupBounds(
    Iterable<Caption> members, {
    required bool timeline,
    TimeMap? map,
  }) {
    final spans = timeline || members.any((l) => l.outputTime)
        ? members.expand((map ?? timeMap).timelineSpans)
        : members;
    Duration? start, end;
    for (final span in spans) {
      if (start == null || span.start < start) start = span.start;
      if (end == null || span.end > end) end = span.end;
    }
    return start == null ? null : (start: start, end: end!);
  }

  bool get canMoveForward => _canMove(1);
  bool get canMoveBackward => _canMove(-1);

  /// A sound or an effect is copied only where it does not play on top of
  /// the same sound or effect, such as the original or an earlier copy.
  /// Without such a place there is nothing to duplicate.
  bool get canDuplicate {
    final layer = selected;
    if (layer == null) return false;
    if (layer.isTime) return _duplicateStart(layer) != null;
    return layer.isForeground || _besideCopy(layer) != null;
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
  }) {
    final next = timeMap
        .neighbors(start, exceptId: exceptId, exceptGroup: exceptGroup)
        .after;
    return next != null && next.start < end ? next : null;
  }

  /// Edges and drags stop at neighboring edits without jumping across one.
  ({Duration min, Duration max}) timeBounds(Caption layer) {
    final gap = timeMap.neighbors(layer.start, exceptId: layer.id);
    return (
      min: gap.before?.end ?? Duration.zero,
      max: gap.after?.start ?? duration,
    );
  }

  /// Only two active, touching slow motions can trade footage across a
  /// pause. Gaps, bypassed edits and the cut boundaries stay independent.
  PauseRoll? pauseRoll(int id) {
    final index = layers.indexWhere((layer) => layer.id == id);
    if (index < 1 || index + 1 >= layers.length) return null;
    final pause = layers[index];
    final left = layers[index - 1];
    final right = layers[index + 1];
    if (pause.timing?.kind != TimeKind.pause ||
        left.timing?.kind != TimeKind.slowMotion ||
        right.timing?.kind != TimeKind.slowMotion ||
        left.end != pause.start ||
        right.start != pause.end ||
        left.bypassed ||
        pause.bypassed ||
        right.bypassed ||
        pause.start <= framing.start ||
        pause.end >= framing.end) {
      return null;
    }
    final original = _gesture?.layers.elementAtOrNull(index);
    return PauseRoll._(
      left,
      right,
      timeMap,
      original != null && original.id == id ? original.start : pause.start,
    );
  }

  /// Move the selected hold without changing its length. Write both
  /// adjoining cuts together so no intermediate time track can overlap.
  void movePause(Duration start, {Object? coalesceKey}) {
    final pause = selected;
    if (!ready ||
        pause == null ||
        pause.timing?.kind != TimeKind.pause ||
        start == pause.start) {
      return;
    }
    final end = start + TimeKind.pause.duration;
    final moved = pause.copyWith(start: start, end: end);
    final roll = pauseRoll(pause.id);
    if (roll == null) {
      update(moved, coalesceKey: coalesceKey);
      return;
    }
    if (start < roll.min || start > roll.max) return;
    final index = _index;
    final next = [...layers]
      ..[index - 1] = roll.left.copyWith(end: start)
      ..[index] = moved
      ..[index + 1] = roll.right.copyWith(start: end);
    _change(
      next,
      pause.id,
      coalesceKey: coalesceKey,
      change: _LayerChange.rollPause,
    );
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

  /// A relink can attach a newer project to the video already open here.
  Future<void> reloadIfChanged() async {
    final key = _sourceKey;
    final generation = _generation;
    if (key == null || !ready || hasUnsavedEdits(key)) return;
    if (await _store.isLatest(key, _projectId)) return;
    if (generation != _generation || hasUnsavedEdits(key)) return;
    await open(_video, reload: true);
  }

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
    _current = _Snapshot.empty(video);
    _loadState = video == null
        ? ProjectLoadState.closed
        : ProjectLoadState.loading;
    _undo.clear();
    _redo.clear();
    _revision++;
    _coalesce = null;
    _checked = const {};
    _unreadable = false;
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
      project?.checkReadable(video);
      await _prepareLayers(restored, generation);
      if (generation != _generation) return;
      _projectId = project?.projectId;
      _loadState = project == null
          ? ProjectLoadState.newProject
          : ProjectLoadState.loaded;
      _current = _Snapshot(
        layers: restored,
        map: TimeMap(
          layers: restored,
          start: start,
          end: end,
          sourceFrame: video.sourceFrame,
        ),
        crop: crop,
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
      _select(id, spanIndex: spanIndex, group: false);

  /// Select a group through its leading member [id].
  void selectGroup(int id) {
    final group = layers.where((l) => l.id == id).firstOrNull?.groupId;
    if (group != null) _select(id, group: true);
  }

  void _select(int? id, {int? spanIndex, required bool group}) {
    final same = _current.selection.id == id && groupSelected == group;
    if (!ready ||
        same && (spanIndex == null || spanIndex == selection.span) ||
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
    _current = _current.select((id: id, span: index, group: group));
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
        end - start < minimumCut(duration)) {
      return;
    }
    _updateRecording(next, sourceMuted: sourceMuted, coalesceKey: coalesceKey);
  }

  void _updateRecording(
    ProjectFraming frame, {
    required bool sourceMuted,
    Object? coalesceKey,
  }) {
    final map = timeMap.withCut(frame.start, frame.end);
    _publish(
      _Snapshot(
        layers: _ripple(layers, map),
        map: map,
        selection: _current.selection,
        crop: frame.crop,
        sourceMuted: sourceMuted,
        trial: frame == framing ? _current.trial : null,
        beepOffsets: _current.beepOffsets,
      ),
      coalesceKey,
    );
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

  /// Adds a library sound at [at] on the video of [map]. Returns where to
  /// seek on the video and whether the sound was added.
  ({Duration start, bool added}) addSoundAt({
    required String id,
    required String label,
    required Duration duration,
    required Duration at,
    TimeMap? map,
  }) {
    final clock = map ?? timeMap;
    if (id == SoundSource.censorId) {
      final footage = clock.footageInsertionRange(
        at,
        duration,
        frame: sourceFrame,
      );
      if (footage == null) return (start: at, added: false);
      final added = addSound(
        id: id,
        label: label,
        start: footage.start,
        end: footage.end,
        duration: duration,
      );
      // Keep the chosen play of a repeat. Only a beep moved back from
      // the end needs a new seek, to the first bar of the actual footage.
      final seek = added && footage.movedBack
          ? clock.timelineSpans(selected!).first.start
          : clampTimelinePosition(at, clock.start, clock.timelineEnd);
      return (start: seek, added: added);
    }
    final range = clock.insertionRange(at, duration);
    final added = addSound(
      id: id,
      label: label,
      start: range.start,
      end: range.end,
      duration: duration,
      outputTime: true,
    );
    return (start: range.start, added: added);
  }

  /// [start] and [end] are on the video clock when [outputTime] is set. A
  /// censor beep still goes onto the recording clock, see [_newOnFootage].
  /// Returns whether the sound was added.
  bool addSound({
    required String id,
    required String label,
    required Duration start,
    required Duration end,
    required Duration duration,
    bool outputTime = false,
  }) {
    if (!ready || duration <= Duration.zero) return false;
    final censor = id == SoundSource.censorId;
    final limit = outputTime ? timelineDuration : this.duration;
    final from = clampTimelinePosition(start, Duration.zero, limit);
    // On the video clock a censor beep keeps the length of the footage it
    // covers, which can play for less of the video, as on Speed Up. Its
    // footage stays inside the recording.
    final to = censor && outputTime
        ? (end > from ? end : from)
        : clampTimelinePosition(end, from, limit);
    if (to <= from) return false;
    final span = to - from;
    final available = censor ? span : duration;
    final layer = _newOnFootage(
      Caption(
        id: _nextId,
        text: label,
        start: from,
        end: span > available ? from + available : to,
        outputTime: outputTime,
        soundId: id,
        soundDuration: available,
        duck: SoundSource.defaultDuck(id),
      ),
      timeMap,
    );
    if (layer == null || !layer.validSound) return false;
    _nextId++;
    _insert(layer);
    return true;
  }

  /// Turns a range on the video clock into a range of the recording with the
  /// same length, clamped to the recording. It starts on the frame that the
  /// video shows at [start], also in a later play of a repeat. For a new
  /// layer on a hold or on the last frame of an edit, that is the next free
  /// footage. A layer that moves in [direction] follows [start] exactly
  /// instead. A backward play shows the end of the range first, so there
  /// the range ends on that frame and plays from [start] when the rest of
  /// that play is long enough. Otherwise a new layer starts later, never
  /// before [start]. Without time edits the range stays the same. See
  /// [TimeMap.footageAt].
  ({Duration start, Duration end}) _toRecordingClock(
    Duration start,
    Duration end, {
    TimeMap? map,
    int? direction,
  }) {
    final range = (map ?? timeMap).footageAt(
      start,
      end - start,
      frame: sourceFrame,
      direction: direction,
    );
    final from = clampTimelinePosition(range.start, Duration.zero, duration);
    return (start: from, end: clampTimelinePosition(range.end, from, duration));
  }

  /// A layer that follows the footage (see [Caption.followsFootage]) placed
  /// on the video clock moves onto the recording clock where [map] shows
  /// it. Null when no footage is left for it.
  Caption? _onFootage(Caption layer, [TimeMap? map]) {
    if (!layer.outputTime || !layer.followsFootage) return layer;
    final range = _toRecordingClock(layer.start, layer.end, map: map);
    if (range.end <= range.start) return null;
    return layer.trimTo(range.start, range.end).copyWith(outputTime: false);
  }

  /// A new layer goes onto the footage like [_onFootage]. Null when none of
  /// that footage plays in the video, for example on a still frame that
  /// ends it, where nothing plays after the hold. Also null when it would
  /// need footage from before the recording starts. At the end of the video
  /// a beep in a backward play ends on the frame at the playhead, see
  /// [TimeMap.footageAt]. Cut short at the start of the recording, it would
  /// lose part of its length.
  Caption? _newOnFootage(Caption layer, TimeMap map) {
    final kept = _onFootage(layer, map);
    if (kept == null || identical(kept, layer)) return kept;
    if (kept.start == Duration.zero &&
        kept.end < duration &&
        kept.end - kept.start < layer.end - layer.start) {
      return null;
    }
    return kept.start < map.end && kept.end > map.start ? kept : null;
  }

  /// A copy goes onto the footage like [_onFootage], but whole: null when it
  /// would start before the video, or when the recording has not enough
  /// footage left for a beep there.
  Caption? _copyOnFootage(Caption copy, [TimeMap? map]) {
    if (copy.start.isNegative) return null;
    final kept = _onFootage(copy, map);
    if (kept == null || kept.end - kept.start != copy.end - copy.start) {
      return null;
    }
    return kept;
  }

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
    if (map.timelineEnd - position <= sourceFrame) {
      at = kind == TimeKind.pause ? last : map.end - kind.duration;
      for (final layer in map.edits) {
        if (layer.start < map.end && layer.end > at) {
          at = layer.end;
        }
      }
      if (at >= map.end) at = last;
    } else {
      at = map.timeInsertionSource(position, frame: sourceFrame);
    }
    final start = at < map.start ? map.start : at;
    var end = start + kind.duration;
    if (end > map.end) end = map.end;
    final gap = map.neighbors(start);
    if (gap.after case final next?
        when next.start > start && next.start < end) {
      end = next.start;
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
    final previous = gap.before?.end ?? Duration.zero;
    final floor = previous > map.start ? previous : map.start;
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
    var next = [...this.layers, ...added];
    if (!Caption.validTimeTrack(next)) return false;
    // A censor beep goes onto the footage the finished video shows there,
    // including the preset's own time edits.
    if (added.any((l) => l.outputTime && l.followsFootage)) {
      final map = timeMap.withLayers(next);
      var footage = <Caption>[];
      for (final layer in added) {
        // Like an invalid member, a beep with no footage that plays there
        // keeps the whole preset out.
        final kept = _newOnFootage(layer, map);
        if (kept == null) return false;
        footage.add(kept);
      }
      if (!timed) footage = _underTitles(added, footage, map) ?? footage;
      added
        ..clear()
        ..addAll(footage);
      next = [...this.layers, ...added];
    }
    if (!_groupFits(next, _nextGroupId)) return false;
    endGesture();
    _nextId += added.length;
    _nextGroupId++;
    _change(Caption.ordered(next), added.first.id);
    return true;
  }

  /// The members of a new preset without time edits, [requested] on the
  /// video and [placed] with their censor beeps on the footage of [map]. A
  /// beep that cannot start in its place, for example late in a short
  /// Reverse, starts later. Like a moved group, the whole preset then moves
  /// on to where every beep starts in its place under its title, see
  /// [_settleBeeps]. Null when nothing needs to move, or when the preset
  /// cannot move that far inside the video.
  List<Caption>? _underTitles(
    List<Caption> requested,
    List<Caption> placed,
    TimeMap map,
  ) {
    final titles = requested.where((l) => !l.followsFootage);
    if (titles.isEmpty || titles.any((l) => !l.outputTime)) return null;
    final beeps = <Caption>[];
    final bars = <int, Duration>{};
    var delay = Duration.zero;
    for (final (i, layer) in requested.indexed) {
      if (!layer.followsFootage || !layer.outputTime) continue;
      final beep = placed[i];
      // A new beep never starts before the bar it was asked for.
      final landed = map
          .timelineSpans(beep)
          .map((bar) => bar.start)
          .where((start) => start >= layer.start - _landingSlack)
          .fold<Duration?>(null, (a, b) => a == null || b < a ? b : a);
      if (landed != null && landed - layer.start > delay) {
        delay = landed - layer.start;
      }
      beeps.add(beep);
      bars[beep.id] = layer.start;
    }
    if (delay <= _landingSlack) return null;
    final settled = _settleBeeps(beeps, bars, delay, later: true, map: map);
    if (settled == null) return null;
    final moved = [
      for (final layer in placed)
        settled.placed[layer.id] ??
            (layer.outputTime
                ? layer.copyWith(
                    start: layer.start + settled.delta,
                    end: layer.end + settled.delta,
                  )
                : layer),
    ];
    // The preset stays inside the video. Moved past its end, a title would
    // play in the margin, where it is never seen.
    return moved.every((l) => !l.outputTime || l.end <= map.timelineEnd)
        ? moved
        : null;
  }

  /// The selected [layers] as a new preset saves them, before the preset
  /// library stores them. A preset without time edits goes onto the video
  /// where it is inserted, so with a title each censor beep is saved where
  /// it plays under that title on [map], the video the layers were chosen
  /// on, by default the current one. Of its plays, that is the one that
  /// last moved with its group, or else the one nearest a title, see
  /// [_beepOffset]. The beep keeps the length of the footage it masks.
  /// Beeps alone keep their spacing on the recording, and with a time edit
  /// they stay on the recording with it.
  List<Caption> presetLayers(List<Caption> layers, {TimeMap? map}) {
    if (layers.any((l) => l.isTime)) return layers;
    final clock = map ?? timeMap;
    final titles = [
      for (final layer in layers)
        if (!layer.followsFootage)
          for (final span in clock.timelineSpans(layer)) span.start,
    ];
    if (titles.isEmpty) return layers;
    final reference = titles.reduce((a, b) => a < b ? a : b);
    Caption seen(Caption beep) {
      // The play a grouped beep last moved with counts from the group's
      // own first title, which the selection can leave out.
      final group = beep.groupId;
      final own = [
        if (group != null)
          for (final layer in this.layers)
            if (layer.groupId == group && !layer.followsFootage)
              for (final span in clock.timelineSpans(layer)) span.start,
      ];
      final bar =
          reference +
          _beepOffset(
            group,
            beep,
            titles,
            reference,
            map: clock,
            keptFrom: own.isEmpty ? null : own.reduce((a, b) => a < b ? a : b),
          );
      return beep.copyWith(
        start: bar,
        end: bar + (beep.end - beep.start),
        outputTime: true,
      );
    }

    return [
      for (final layer in layers)
        if (layer.isCensor && !layer.outputTime) seen(layer) else layer,
    ];
  }

  /// Saves the selected [layers] as preset [name] in [library], as
  /// [presetLayers] prepares them on [map], the video they were chosen on,
  /// by default the current one.
  Future<FunPreset> savePreset(
    FunLibrary library,
    String name,
    List<Caption> layers, {
    TimeMap? map,
  }) {
    final clock = map ?? timeMap;
    return library.save(
      name,
      presetLayers(layers, map: clock),
      timeline: clock,
    );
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
    final current = _current.selection.id;
    final selection = members.contains(current) ? current : members.last;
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
      _current.selection.id ?? members.first,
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
  /// reaction, while any other footage layer follows each play. A censor beep
  /// follows each play either way. When group membership changes, keep what
  /// plays: a layer whose timing would change moves onto the video clock
  /// where it is seen now, one layer per play.
  List<Caption> _keepPlayback(List<Caption> next) {
    final before = timeMap;
    if (before.plan == null) return next;
    final after = timeMap.withLayers(next);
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
            when !layer.followsFootage &&
                !layer.outputTime &&
                moves(old, layer))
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
    final after = timeMap.withLayers(next);
    var count = 0;
    for (final (i, layer) in next.indexed) {
      final old = layers[i];
      if (layer.groupId == old.groupId ||
          layer.followsFootage ||
          layer.outputTime) {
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
      _current.selection.id,
    );
  }

  void removeGroup() {
    final group = selected?.groupId;
    if (group == null) return;
    _change(layers.where((l) => l.groupId != group).toList(), null);
  }

  bool _groupFits(List<Caption> next, int group) {
    final members = next.where((l) => l.groupId == group);
    late final map = timeMap.withLayers(next);
    late final limit = members.any((l) => l.isTime)
        ? map.timelineDuration(duration)
        : timelineDuration;
    return members.every(
      (l) => !l.start.isNegative && l.end <= (l.outputTime ? limit : duration),
    );
  }

  /// How far the time edits of a group can move before one of them would
  /// touch a time edit outside the group or leave the recording.
  /// Only the outside edges of consecutive members can hit a neighbor.
  ({Duration min, Duration max, Caption? before, Caption? after})? _groupRoom(
    int group,
  ) {
    Duration? min, max;
    Caption? before, after;
    final edits = timeMap.edits;
    for (final (i, member) in edits.indexed) {
      if (member.groupId != group) continue;
      final left = i == 0 ? null : edits[i - 1];
      final right = edits.elementAtOrNull(i + 1);
      if (left?.groupId != group) {
        final low = (left?.end ?? Duration.zero) - member.start;
        if (min == null || low > min) {
          min = low;
          before = left;
        }
      }
      if (right?.groupId != group) {
        final high = (right?.start ?? duration) - member.end;
        if (max == null || high < max) {
          max = high;
          after = right;
        }
      }
    }
    if (min == null || max == null) return null;
    return (min: min, max: max, before: before, after: after);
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
    final move = _groupMove(
      group,
      start,
      timeline: timeline,
      stopAtEdits: stopAtEdits,
      onConflict: onConflict,
    );
    if (move == null) return false;
    if (identical(move.layers, layers)) return true;
    _change(
      move.layers,
      _current.selection.id,
      coalesceKey: coalesceKey,
      change: _LayerChange.moveGroup,
      beepOffsets: move.offsets,
    );
    return true;
  }

  /// A step can stop at a neighbor, change the length of the group at
  /// a cut or skip a hold for a beep. Project the same move we would commit.
  ({Duration start, Duration end})? groupStepBounds(int group, Duration start) {
    final move = _groupMove(group, start, timeline: true, stopAtEdits: true);
    if (move == null || identical(move.layers, layers)) return null;
    return _groupBounds(
      move.layers.where((l) => l.groupId == group),
      timeline: true,
      map: timeMap.withLayers(move.layers),
    );
  }

  _GroupMove? _groupMove(
    int group,
    Duration start, {
    required bool timeline,
    required bool stopAtEdits,
    ValueChanged<Caption>? onConflict,
  }) {
    final members = _orderedGroup(group);
    if (members.isEmpty) return null;
    final unchanged = (layers: layers, offsets: null);
    final onResult = timeline || members.any((l) => l.outputTime);
    final bounds = _groupBounds(members, timeline: onResult)!;
    final limit = onResult ? timelineDuration : duration;
    final latest = limit - (bounds.end - bounds.start);
    final target = clampTimelinePosition(start, Duration.zero, latest);
    var delta = target - bounds.start;
    if (delta == Duration.zero) return unchanged;
    final hasTime = members.any((l) => l.isTime);
    // A time edit cannot be used to invert its own new position: moving
    // through its pause would otherwise keep mapping back to the same frame.
    var sourceDelta = delta;
    if (hasTime) {
      // On the video, the group's first time edit moves as far as the
      // members on the video clock, so the reaction keeps its distance to
      // its titles, also across a speed change or a Pause outside the group.
      final edit = members.firstWhere((l) => l.isTime);
      late final others = timeMap.without(edit, wholeGroup: true);
      final anchor = onResult
          ? others.timelinePosition(edit.start)
          : bounds.start;
      final origin = onResult ? edit.start : bounds.start;
      if (onResult) {
        sourceDelta = others.timeEditSource(anchor + delta) - origin;
      }
      final room = stopAtEdits ? _groupRoom(group) : null;
      if (room != null && (sourceDelta < room.min || sourceDelta > room.max)) {
        final early = sourceDelta < room.min;
        sourceDelta = early ? room.min : room.max;
        final landed = onResult
            ? others.timelinePosition(origin + sourceDelta)
            : bounds.start + sourceDelta;
        delta = landed - anchor;
        if (early ? room.before : room.after case final other?) {
          onConflict?.call(other);
        }
        if (sourceDelta == Duration.zero) return unchanged;
      }
    }
    Caption move(Caption layer, Duration by) =>
        layer.copyWith(start: layer.start + by, end: layer.end + by);
    // Older members that appear once per play of a Replay, Boomerang or
    // Stutter stay on the recording clock. Converting each play into its own
    // layer would make the moved group play the reaction several times. A
    // censor beep follows its bar instead.
    final repeated =
        onResult &&
        !hasTime &&
        members.any(
          (l) =>
              !l.outputTime &&
              !l.followsFootage &&
              timeMap.timelineSpans(l).length > 1,
        );
    // A censor beep moves to the footage shown where its bar lands and
    // keeps the length of the footage it masks. Like a dragged bar, it
    // follows the group frame by frame, also onto the end of an edit. Where
    // no beep can start, such as on a Pause or late in a short Reverse, it
    // lands just beyond. The whole group then moves as far, so every beep
    // keeps its place under its title. In a group with time edits, a beep
    // follows its titles on the video, on the video that the moved time
    // edits make. There the time edits have moved as far as asked, so the
    // move is refused where a beep cannot start under its title. Without a
    // title on the video, the beeps move on the recording with the time
    // edits and keep covering the same words in every play.
    final beeps = [
      if (onResult &&
          (!hasTime || members.any((l) => l.outputTime && !l.followsFootage)))
        for (final layer in members)
          if (layer.isCensor && !layer.outputTime) layer,
    ];
    final titles = [
      if (beeps.isNotEmpty)
        for (final member in members)
          if (!member.followsFootage)
            for (final span in timeMap.timelineSpans(member)) span.start,
    ];
    final placed = <int, Caption>{};
    Map<(int, int), Duration>? offsets;
    if (beeps.isNotEmpty && titles.isEmpty) {
      // The group moves no further than the recording has footage for a
      // beep.
      final shifted = _shiftedBeeps(beeps, delta);
      if (shifted == null) return null;
      placed.addAll(shifted);
    } else if (beeps.isNotEmpty) {
      final edits = [
        if (hasTime)
          for (final layer in layers)
            if (layer.isTime)
              layer.groupId == group ? move(layer, sourceDelta) : layer,
      ];
      // An overlap with another time edit is refused below, with the edit
      // it overlaps.
      if (Caption.validTimeTrack(edits)) {
        final settled = _beepsUnder(
          group,
          beeps,
          titles,
          delta,
          map: hasTime ? timeMap.withLayers(edits) : null,
        );
        if (settled == null || hasTime && settled.delta != delta) {
          return null;
        }
        delta = settled.delta;
        placed.addAll(settled.placed);
        offsets = {
          for (final MapEntry(key: beep, value: offset)
              in settled.offsets.entries)
            (group, beep): offset,
        };
      }
    }
    if (repeated) sourceDelta = _repeatedGroupShift(members, delta);

    final next = [
      for (final layer in layers)
        if (layer.groupId != group)
          layer
        else if (placed[layer.id] case final beep?)
          beep
        else if (onResult && !hasTime && !repeated && timeMap.plan != null)
          move(
            timeMap.timelineSpans(layer).single.copyWith(outputTime: true),
            delta,
          )
        else
          move(layer, layer.outputTime ? delta : sourceDelta),
    ];
    if (listEquals(next, layers)) return unchanged;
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
      return null;
    }
    if (!_groupFits(next, group)) return null;
    return (layers: Caption.ordered(next), offsets: offsets);
  }

  /// Footage rounding moves a bar at most a few microseconds beyond where
  /// it was asked to land, see [TimeMap.footageAt].
  static const _landingSlack = Duration(microseconds: 10);

  /// A beep this close to the start of its title counts as under it.
  static const _underTitle = Duration(milliseconds: 1);

  /// How often a group may move on for a beep that cannot start where it
  /// lands before the move is refused, see [_settleBeeps].
  static const _settleTries = 64;

  /// Where each censor beep of a group sat after the group last moved: the
  /// offset of its bar from the group's first other bar, keyed by group and
  /// beep. A beep shows once per play of its footage, so its bars alone
  /// cannot tell which play follows the title. This keeps the same play
  /// press after press and through a drag.
  Map<(int, int), Duration> get _beepOffsets => _current.beepOffsets;

  /// The offset of the bar of censor beep [beep] that moves with the other
  /// members of [group], from [reference], the first of their bars at
  /// [titles]. After a move it is the offset that move kept, while a bar is
  /// still there. That offset counts from [keptFrom], the first bar of all
  /// the group's other members, by default [reference]. Otherwise, and
  /// without a group, it is the bar nearest to a title. A bar within
  /// [_underTitle] of a title counts as under it, so footage rounding never
  /// adds up press after press. The bars are those of [map], by default the
  /// current video.
  Duration _beepOffset(
    int? group,
    Caption beep,
    List<Duration> titles,
    Duration reference, {
    TimeMap? map,
    Duration? keptFrom,
  }) {
    final bars = [
      for (final span in (map ?? timeMap).timelineSpans(beep)) span.start,
    ];
    final kept = group == null ? null : _beepOffsets[(group, beep.id)];
    final origin = keptFrom ?? reference;
    if (kept != null &&
        bars.any((bar) => (bar - origin - kept).abs() <= _underTitle)) {
      return kept + origin - reference;
    }
    ({Duration bar, Duration title})? nearest;
    for (final bar in bars) {
      for (final title in titles) {
        if (nearest == null ||
            (title - bar).abs() < (nearest.title - nearest.bar).abs()) {
          nearest = (bar: bar, title: title);
        }
      }
    }
    final (:bar, :title) = nearest!;
    return ((title - bar).abs() <= _underTitle ? title : bar) - reference;
  }

  /// The censor [beeps] of [group] when the bars of its other members, at
  /// [titles], move [delta] on the video. Each beep keeps its place under
  /// them, see [_beepOffset], and where a beep cannot start there the delta
  /// grows, see [_settleBeeps]. The beeps land on the footage of [map], the
  /// video after the move, by default the current one. [offsets] holds those
  /// places by beep, from the first title. Null when a beep runs out of
  /// footage.
  ({Duration delta, Map<int, Caption> placed, Map<int, Duration> offsets})?
  _beepsUnder(
    int group,
    List<Caption> beeps,
    List<Duration> titles,
    Duration delta, {
    TimeMap? map,
  }) {
    final reference = titles.reduce((a, b) => a < b ? a : b);
    final offsets = {
      for (final beep in beeps)
        beep.id: _beepOffset(group, beep, titles, reference),
    };
    final settled = _settleBeeps(
      beeps,
      {for (final beep in beeps) beep.id: reference + offsets[beep.id]!},
      delta,
      later: !delta.isNegative,
      map: map,
    );
    if (settled == null) return null;
    return (delta: settled.delta, placed: settled.placed, offsets: offsets);
  }

  /// Where the censor [beeps] of a group land when the members they follow
  /// move [delta] on the video. The bar of each beep at [bars] moves as far
  /// onto the footage shown there, see [_beepMoved]. Where a beep cannot
  /// start, the delta grows to where it lands, [later] toward the end of
  /// the video, until every beep starts at its bar plus the same delta.
  /// Null when the recording runs out of footage for a beep first, or when
  /// no such delta turns up.
  ({Duration delta, Map<int, Caption> placed})? _settleBeeps(
    List<Caption> beeps,
    Map<int, Duration> bars,
    Duration delta, {
    required bool later,
    TimeMap? map,
  }) {
    for (var tries = 0; tries < _settleTries; tries++) {
      var further = delta;
      final placed = <int, Caption>{};
      for (final beep in beeps) {
        final bar = bars[beep.id]!;
        final moved = _beepMoved(
          beep,
          bar + delta,
          later: later,
          first: false,
          map: map,
        );
        if (moved == null) return null;
        placed[beep.id] = moved.beep;
        final by = moved.landed - bar;
        if ((by - delta).abs() > _landingSlack &&
            (later ? by > further : by < further)) {
          further = by;
        }
      }
      if (further == delta) return (delta: delta, placed: placed);
      delta = further;
    }
    return null;
  }

  /// A group of censor [beeps] alone moves all of them by the same footage,
  /// so they keep their spacing on the recording. The group starts with
  /// the first bar of its beeps, which moves [delta]. One of the beeps
  /// leads: its first bar moves there like a single beep (see
  /// [_beepMoved]), and the others follow. In a backward play a later beep
  /// can show first, so each beep is tried as the leader. The group then
  /// starts as close to its new place as the plays allow, never on the
  /// other side of where it was. Toward the end, where no shift moves it
  /// on within a play, it moves on to where that play ends. Null when it
  /// cannot move that way.
  Map<int, Caption>? _shiftedBeeps(List<Caption> beeps, Duration delta) {
    Duration first(Caption beep) => timeMap
        .timelineSpans(beep)
        .map((bar) => bar.start)
        .reduce((a, b) => a < b ? a : b);
    final later = !delta.isNegative;
    final from = beeps.map(first).reduce((a, b) => a < b ? a : b);
    var target = from + delta;
    for (var tries = 0; tries < _settleTries; tries++) {
      if (_shiftedTo(beeps, target, from: from, later: later, first: first)
          case final shifted?) {
        return shifted;
      }
      if (!later) return null;
      final end = timeMap.editPassEnd(target);
      if (end == null) return null;
      target = end;
    }
    return null;
  }

  /// The beeps of [_shiftedBeeps] with the group's first bar, now at
  /// [from], moved to [target], or null when no beep can lead it there.
  Map<int, Caption>? _shiftedTo(
    List<Caption> beeps,
    Duration target, {
    required Duration from,
    required bool later,
    required Duration Function(Caption) first,
  }) {
    ({Map<int, Caption> beeps, Duration start})? best;
    for (final leader in beeps) {
      final moved = _beepMoved(leader, target, later: later, first: true);
      if (moved == null) continue;
      final shift = moved.beep.start - leader.start;
      final shifted = <int, Caption>{};
      for (final beep in beeps) {
        final start = beep.start + shift;
        final end = beep.end + shift;
        if (start.isNegative || end > duration) break;
        shifted[beep.id] = beep.copyWith(start: start, end: end);
      }
      if (shifted.length < beeps.length) continue;
      final start = shifted.values.map(first).reduce((a, b) => a < b ? a : b);
      if (later ? start <= from : start >= from) continue;
      // Toward the end, a group that reaches its new place beats one that
      // stops short of it, and the nearest one wins.
      final reaches = !later || start >= target - _landingSlack;
      final current = best?.start;
      final better =
          current == null ||
          (later
              ? (reaches
                    ? current < target - _landingSlack || start < current
                    : current < target - _landingSlack && start > current)
              : start > current);
      if (better) best = (beeps: shifted, start: start);
    }
    return best?.beeps;
  }

  /// [beep] of a moving group, with its bar moved to [target]. It goes onto
  /// the footage shown there, or just beyond it, [later] toward the end of
  /// the video, see [TimeMap.footageAt], and [landed] is where its bar
  /// starts then. With [first], in a group of beeps alone, that bar is its
  /// first play. Null when the recording has not enough footage left for
  /// the whole beep there.
  ({Caption beep, Duration landed})? _beepMoved(
    Caption beep,
    Duration target, {
    required bool later,
    required bool first,
    TimeMap? map,
  }) {
    final clock = map ?? timeMap;
    final length = beep.end - beep.start;
    var at = target;
    while (true) {
      final range = _toRecordingClock(
        at,
        at + length,
        map: clock,
        direction: later ? 1 : -1,
      );
      if (range.end - range.start != length) return null;
      final moved = beep.copyWith(start: range.start, end: range.end);
      final starts = [
        for (final span in clock.timelineSpans(moved)) span.start,
      ];
      if (first) {
        // A later play of a repeat shows footage that already played. A
        // beep moving toward the end goes on past that play, so that its
        // first play moves on too.
        if (later && starts.first < at - _landingSlack) {
          if (clock.editPassEnd(at) case final end?) {
            at = end;
            continue;
          }
        }
        return (beep: moved, landed: starts.first);
      }
      // Of its plays, the one that starts on [at] or just beyond it.
      Duration? landed;
      for (final start in starts) {
        if (later ? start < at - _landingSlack : start > at + _landingSlack) {
          continue;
        }
        if (landed == null || (later ? start < landed : start > landed)) {
          landed = start;
        }
      }
      return (beep: moved, landed: landed ?? at);
    }
  }

  /// The recording shift that moves the first appearance of a group's
  /// footage members by [delta] on the timeline, as closely as the plays
  /// allow. The first appearance cannot start inside a later play. Censor
  /// beeps follow their bars instead, see [_beepMoved].
  Duration _repeatedGroupShift(List<Caption> members, Duration delta) {
    final map = timeMap;
    final footage = members
        .where((l) => !l.outputTime && !l.followsFootage)
        .toList();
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
  /// of a projected bar grows with its recording position. It can stay
  /// flat, for example while a bar's first play is the part before a whole
  /// Reverse. The value then starts that flat stretch, so the layer keeps
  /// no sliver of the footage beyond it.
  static Duration _solve(
    Duration target,
    Duration low,
    Duration high,
    Duration Function(Duration) edge,
  ) {
    // The first value in low–[to] whose edge reaches [goal].
    int first(Duration goal, int to) {
      var from = low.inMicroseconds;
      while (from < to) {
        final middle = from + (to - from) ~/ 2;
        if (edge(Duration(microseconds: middle)) < goal) {
          from = middle + 1;
        } else {
          to = middle;
        }
      }
      return from;
    }

    if (high <= low) return low;
    final found = Duration(microseconds: first(target, high.inMicroseconds));
    if (found > low) {
      final before = found - const Duration(microseconds: 1);
      final reached = edge(before);
      if ((target - reached).abs() < (edge(found) - target).abs()) {
        return Duration(microseconds: first(reached, before.inMicroseconds));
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

    for (final other in timeMap.edits) {
      if (other.end <= from || other.start >= to) continue;
      consider(other.start);
      if (other.end > cursor) cursor = other.end;
    }
    consider(to);
    return result;
  }

  /// Where a copy of [layer] may go on its own clock. The cut runs from
  /// [start] to [end], and the whole clock, with the excluded footage, ends
  /// at [limit]. On the video clock the cut ends where [map] ends the video,
  /// by default the current one. A copy with time edits has its own.
  ({Duration start, Duration end, Duration limit}) _cutBounds(
    Caption layer, [
    TimeMap? map,
  ]) => layer.outputTime
      ? (
          start: framing.start,
          end: (map ?? timeMap).timelineEnd,
          limit: timelineDuration,
        )
      : (start: framing.start, end: framing.end, limit: duration);

  bool _inCut(Caption layer, [TimeMap? map]) {
    final bounds = _cutBounds(layer, map);
    return layer.start >= bounds.start && layer.end <= bounds.end;
  }

  /// Whether a copy of a sound or an effect plays on top of the same sound
  /// or effect, such as its original or an earlier copy, where it would
  /// play twice as loud or twice as strong. Text and stickers may share a
  /// moment. [map] is the video clock with the copies, and [layers] are the
  /// other layers on it.
  static bool _stacks(
    TimeMap map,
    Iterable<Caption> layers,
    List<Caption> copies,
  ) {
    for (final copy in copies) {
      if (copy.isTime || copy.isForeground) continue;
      final same = [
        for (final other in layers)
          if (copy.isSound
              ? other.soundId == copy.soundId
              : other.isEffect && other.effect == copy.effect)
            other,
      ];
      if (same.isEmpty) continue;
      final played = map.project(same);
      for (final part in map.project([copy])) {
        if (played.any((p) => p.start < part.end && part.start < p.end)) {
          return true;
        }
      }
    }
    return false;
  }

  /// A copy of [layer] right after it, or else right before it, that does
  /// not play on top of it or of another copy. It stays inside the cut if
  /// the layer is inside it. Null when there is no room.
  Caption? _besideCopy(Caption layer) {
    final length = layer.end - layer.start;
    final bounds = _cutBounds(layer);
    final slots = [
      for (final start in [layer.end, layer.start - length])
        layer.copyWith(start: start, end: start + length),
    ];
    bool within(Caption slot, Duration low, Duration high) =>
        slot.start >= low && slot.end <= high;
    // A copy without time edits leaves the video clock as it is. A copy
    // keeps the clock of its original. Only a censor beep saved on the video
    // clock by an earlier build gets a copy on its footage.
    return [
          for (final slot in slots)
            if (within(slot, bounds.start, bounds.end)) slot,
          if (!_inCut(layer))
            for (final slot in slots)
              if (within(slot, Duration.zero, bounds.limit)) slot,
        ]
        .map(_copyOnFootage)
        .nonNulls
        .where((slot) => !_stacks(timeMap, layers, [slot]))
        .firstOrNull;
  }

  /// Adds a copy of the selected layer, selects it and returns it. A copy of
  /// a sound or an effect goes next to the original, because on top of it,
  /// or of an earlier copy, it would play twice as loud or twice as strong.
  /// Without room next to it, nothing is added.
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
      final beside = _besideCopy(layer);
      if (beside == null) return null;
      copy = beside.copyWith(id: _nextId++);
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
  /// before it when there is no room after it. The copy stays inside the
  /// cut when the group is inside it, and its sounds and effects never play
  /// on top of the same sound or effect, where they would play twice as
  /// loud or strong. Without room on either side, a group of text and stickers
  /// shares the moment, moved aside. Any other group has no copy then.
  ///
  /// [offsets] holds the place under its title of each copied censor beep,
  /// see [_beepOffsets].
  ({List<Caption> layers, Map<(int, int), Duration> offsets})? _groupCopy() {
    final group = selected?.groupId;
    if (!ready || group == null) return null;
    final members = selectedGroup;
    if (members.any((l) => l.isTime)) {
      final copy = _timedGroupCopy(members);
      return copy == null ? null : (layers: copy, offsets: const {});
    }
    final visible = _groupBounds(members, timeline: true)!;
    final length = visible.end - visible.start;
    final inside = members.every(_inCut);
    for (final by in [length, -length]) {
      final copy = _shiftedCopy(group, members, by);
      if (copy != null &&
          (!inside || copy.layers.every(_inCut)) &&
          _groupFits([...layers, ...copy.layers], _nextGroupId) &&
          !_stacks(timeMap, layers, copy.layers) &&
          !_copiesStack(members, copy.layers)) {
        return copy;
      }
    }
    if (!members.every((l) => l.isForeground)) return null;
    double shift(double n) => n > .94 ? n - .04 : n + .04;
    return (
      layers: [
        for (final (i, layer) in members.indexed)
          layer.copyWith(
            id: _nextId + i,
            groupId: _nextGroupId,
            x: shift(layer.x),
            y: shift(layer.y),
          ),
      ],
      offsets: const {},
    );
  }

  /// [members] of [group], a group without time edits, copied [by] later on
  /// the video. A censor beep goes onto the footage shown where its bar
  /// lands, as when the group moves, so it keeps its place under its title.
  /// Where a beep cannot start there, the whole copy moves on. In a group
  /// with other members on the recording, from older projects, every
  /// member on the recording moves [by] on the recording instead. Null when
  /// the copy would start before the video or a beep has not enough footage
  /// left.
  ({List<Caption> layers, Map<(int, int), Duration> offsets})? _shiftedCopy(
    int group,
    List<Caption> members,
    Duration by,
  ) {
    final beeps = [
      for (final layer in members)
        if (layer.followsFootage && !layer.outputTime) layer,
    ];
    final titles = [
      if (members.every((l) => l.outputTime || l.followsFootage))
        for (final member in members)
          if (!member.followsFootage)
            for (final span in timeMap.timelineSpans(member)) span.start,
    ];
    var delta = by;
    var placed = const <int, Caption>{};
    var offsets = const <int, Duration>{};
    if (beeps.isNotEmpty && titles.isNotEmpty) {
      final settled = _beepsUnder(group, beeps, titles, by);
      if (settled == null) return null;
      (:delta, :placed, :offsets) = settled;
    }
    final moved = [
      for (final (i, layer) in _groupMoved(members, (_) => delta).indexed)
        if (placed[members[i].id] case final beep?)
          beep.copyWith(id: layer.id, groupId: layer.groupId)
        else
          layer,
    ];
    if (moved.any((l) => l.start.isNegative)) return null;
    final copy = _footageCopies(moved, timeMap);
    if (copy == null) return null;
    return (
      layers: copy,
      offsets: {
        for (final (i, layer) in members.indexed)
          (_nextGroupId, copy[i].id): ?offsets[layer.id],
      },
    );
  }

  /// Whether two of [copies] play on top of each other longer than the
  /// members they copy, [members] in the same order, see [_stacks]. Each
  /// copied censor beep keeps its place under its title, so on other time
  /// edits two copied beeps can play closer together than their originals.
  /// Members that never play together must have copies that never do.
  /// Members that already do may have copies that do for at most one frame
  /// longer, which footage rounding needs.
  bool _copiesStack(List<Caption> members, List<Caption> copies) {
    for (var i = 0; i < copies.length; i++) {
      for (var j = i + 1; j < copies.length; j++) {
        final before = _together(members[i], members[j]);
        final after = _together(copies[i], copies[j]);
        if (after > before &&
            (before == Duration.zero || after - before > sourceFrame)) {
          return true;
        }
      }
    }
    return false;
  }

  /// How long [a] and [b] play on top of each other on the video when they
  /// are the same sound or effect, see [_stacks].
  Duration _together(Caption a, Caption b) {
    if (!_stacks(timeMap, [b], [a])) return Duration.zero;
    var total = Duration.zero;
    final others = timeMap.project([b]);
    for (final part in timeMap.project([a])) {
      for (final other in others) {
        final start = part.start > other.start ? part.start : other.start;
        final end = part.end < other.end ? part.end : other.end;
        if (start < end) total += end - start;
      }
    }
    return total;
  }

  /// A beep saved on the video clock by an earlier build gets its copy on
  /// the footage that [map] shows there, like a single copy, with its whole
  /// length. Null when a copy would start before the video or a beep has
  /// not enough footage left there, as for any other member that does not
  /// fit.
  List<Caption>? _footageCopies(List<Caption> copies, TimeMap map) {
    final kept = [for (final copy in copies) ?_copyOnFootage(copy, map)];
    return kept.length == copies.length ? kept : null;
  }

  /// [members] as the next group, each moved [by] its own offset.
  List<Caption> _groupMoved(
    List<Caption> members,
    Duration Function(Caption member) by,
  ) => [
    for (final (i, layer) in members.indexed)
      layer.copyWith(
        id: _nextId + i,
        groupId: _nextGroupId,
        start: layer.start + by(layer),
        end: layer.end + by(layer),
      ),
  ];

  /// A group with time edits is copied with its time section, inside the
  /// cut. After the group, the copied section starts as far after the
  /// group's visible end as the group's own section starts after its
  /// visible start. Before the group, the copy ends where the group starts
  /// once the copy's time edits push the group later. The original group
  /// must keep playing as before, and no copied sound or effect may play
  /// on top of the same sound or effect. A group inside the cut has every
  /// copied member inside the cut too, on the video the copy makes.
  List<Caption>? _timedGroupCopy(List<Caption> members) {
    final map = timeMap;
    final visible = _groupBounds(members, timeline: true)!;
    final edits = members.where((l) => l.isTime);
    final first = edits.reduce((a, b) => a.start <= b.start ? a : b);
    final last = edits.map((l) => l.end).reduce((a, b) => a > b ? a : b);
    final inside = members.every(_inCut);
    final recorded = members.where((l) => !l.outputTime);
    final source =
        recorded.map((l) => l.end).reduce((a, b) => a > b ? a : b) -
        recorded.map((l) => l.start).reduce((a, b) => a < b ? a : b);
    final at = map.timelinePosition(first.start);
    // How much longer the group's time edits make the video.
    final added = map.timelinePosition(last) - at - (last - first.start);
    const tick = Duration(microseconds: 1);
    for (final (target, after) in [
      (visible.end + (at - visible.start), true),
      (visible.start + added - (visible.end - at), false),
    ]) {
      var by = map.timelineSource(target) - first.start;
      // Rounding must not move the copied section into the group.
      for (var i = 0; i < 3; i++) {
        final position = map.timelinePosition(first.start + by);
        if (after ? position >= target : position <= target) break;
        by += after ? tick : -tick;
      }
      if (after ? by < source : by > -source) by = after ? source : -source;
      var copy = _groupMoved(members, (_) => by);
      var next = [...layers, ...copy];
      if (!Caption.validTimeTrack(next) ||
          !copy.where((l) => l.isTime).every(_inCut)) {
        continue;
      }
      // Members on the video clock keep their distance to the copied time
      // section, wherever the copy lands on the video.
      final clock = timeMap.withLayers(next);
      final shift = clock.timelinePosition(first.start + by) - at;
      final moved = _footageCopies(
        _groupMoved(members, (l) => l.outputTime ? shift : by),
        clock,
      );
      if (moved == null) continue;
      copy = moved;
      next = [...layers, ...copy];
      if (copy.any((l) => l.start.isNegative) ||
          !_groupFits(next, _nextGroupId) ||
          inside && !copy.every((l) => _inCut(l, clock))) {
        continue;
      }
      // New time edits ripple the video clock members. Those of the group
      // must move together, or the group would stretch over the copy.
      final settled = {
        for (final layer in _ripple(next, clock, from: _current.timeline))
          layer.id: layer,
      };
      final pushed = clock.timelinePosition(first.start) - at;
      final kept = members.every((member) {
        final by = member.outputTime ? pushed : Duration.zero;
        final now = settled[member.id]!;
        return now.start == member.start + by && now.end == member.end + by;
      });
      final copies = {for (final layer in copy) layer.id};
      final others = settled.values.where((l) => !copies.contains(l.id));
      if (kept && !_stacks(clock, others, copy)) return copy;
    }
    return null;
  }

  /// Duplicate the selected layer's group as one step and select the copy.
  bool duplicateGroup() {
    final group = _groupCopy();
    if (group == null) return false;
    final copy = group.layers;
    endGesture();
    _nextGroupId++;
    _nextId += copy.length;
    final leader = copy.reduce((a, b) => a.start <= b.start ? a : b);
    _change(
      Caption.ordered([...layers, ...copy]),
      leader.id,
      change: _LayerChange.duplicateGroup,
      beepOffsets: group.offsets,
    );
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
    _change(next, _current.selection.id);
  }

  void update(Caption layer, {Object? coalesceKey, int? spanIndex}) {
    final current = selected;
    if (!ready || current == null || layer.id != current.id) return;
    // A layer that does not move keeps what it remembers, see
    // [Caption.unmoved].
    layer = layer.withPauseAnchor().unmoved(current);
    if (layer == current ||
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
      // A repeat can disappear during the drag. Measure both the layer
      // and the picked occurrence from the same starting snapshot.
      final origin = _gesture?.selection.id == current.id
          ? _gesture!
          : _current;
      final base = origin.selected!;
      if (_keepsRecordingClock(base)) {
        final mapped = _recordingEdit(
          base,
          layer,
          spanIndex ?? origin.visibleSelection.span,
        );
        if (mapped == null || mapped == current) return;
        layer = mapped;
      }
    }
    final next = [...layers]..[_index] = layer;
    _change(
      layer.isTime && layer.start != current.start
          ? Caption.ordered(next)
          : next,
      layer.id,
      coalesceKey: coalesceKey,
      change: layer.isTime ? _LayerChange.adjustTime : _LayerChange.ordinary,
    );
  }

  /// Hold, repeat and speed choices, switches and fields have no gesture.
  /// Going back to an earlier value restores the layers it rippled away.
  _TimeTrial _timeTrial(int id) {
    final base = _gesture ?? _current;
    final trial = base.trial;
    return trial != null && trial.id == id
        ? trial
        : (id: id, origin: base.timeline);
  }

  /// A member of a Fun preset with a time edit follows the timing of the
  /// whole reaction. An older footage layer inside a Replay, Boomerang or
  /// Stutter appears once per play, and a censor beep masks its footage in
  /// every play. They stay one layer on the recording clock, so editing one
  /// appearance changes all of them.
  bool _keepsRecordingClock(Caption layer) {
    if (layer.isTime || layer.outputTime) return false;
    final group = layer.groupId;
    return layer.followsFootage ||
        group != null &&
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
    // A sound effect plays its own length from its first frame.
    final cue = layer.isCue;
    final moved =
        edited.start != span.start &&
        edited.end - edited.start == span.end - span.start;
    var start = layer.start;
    var end = layer.end;
    // A backward play shows the end of a bar's footage first, so its edges
    // run against the recording. A preset member spreads over the whole
    // reaction instead, which always runs forward.
    final forward =
        map.followsPerformance(layer) || !map.playsBackward(span.start);
    if (moved && layer.followsFootage) {
      // A beep moves onto the footage the video shows where its bar lands
      // and keeps the length of the footage it masks. It follows the bar
      // frame by frame, also onto a hold or the end of an edit.
      final range = _toRecordingClock(
        edited.start,
        edited.start + length,
        direction: edited.start < span.start ? -1 : 1,
      );
      start = clampTimelinePosition(
        range.start,
        Duration.zero,
        duration - length,
      );
      end = start + length;
    } else if (spans.length == 1 && forward) {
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
        if (edited.end != span.end && !cue) {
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
        final at = position - map.start;
        // A backward play's edges stay on its own footage, also at the end
        // of a video that it ends: there it shows its first frame.
        if (pass.reverse) return map.start + pass.edgeAt(at);
        if (position < map.start) return position;
        if (position >= map.timelineEnd) {
          return map.end + (position - map.timelineEnd);
        }
        if (pass.freeze || pass.input <= Duration.zero) {
          return map.start + pass.from + (at - pass.start);
        }
        // The point between frames, also where a backward play ends.
        return map.start + pass.edgeAt(at);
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
        final left = start;
        final right = end;
        // The footage at the bar's edge moved [by]. Dragged inward, an edge
        // whose layer continues into another play measures from the edge of
        // this play's footage. Dragged outward, it only adds footage, so
        // what the layer covers in another play stays.
        Duration moveEdge(
          TimePass pass,
          Duration position,
          Duration by, {
          required bool lower,
          required bool outward,
        }) {
          final current = lower ? left : right;
          final at = position - map.start;
          var from = current;
          if (!pass.freeze &&
              pass.input > Duration.zero &&
              at >= pass.start &&
              at <= pass.end) {
            final bound = map.start + (lower ? pass.from : pass.to);
            if (lower ? current < bound : current > bound) from = bound;
          }
          final next = from + by;
          if (!outward) return next;
          return lower
              ? (next < current ? next : current)
              : (next > current ? next : current);
        }

        if (edited.start != span.start) {
          final (:by, :pass) = shift(span.start, edited.start);
          final outward = edited.start < span.start;
          if (pass.reverse) {
            end = moveEdge(
              pass,
              span.start,
              by,
              lower: false,
              outward: outward,
            );
          } else {
            start = moveEdge(
              pass,
              span.start,
              by,
              lower: true,
              outward: outward,
            );
          }
        }
        if (edited.end != span.end && !cue) {
          final (:by, :pass) = shift(span.end, edited.end, right: true);
          final outward = edited.end > span.end;
          if (pass.reverse) {
            start = moveEdge(pass, span.end, by, lower: true, outward: outward);
          } else {
            end = moveEdge(pass, span.end, by, lower: false, outward: outward);
          }
        }
      }
    }
    if (cue) end = start + (edited.end - edited.start);
    // A censor beep covers its footage like a visual, and its tone fills
    // the new interval.
    final result = layer.isCensor
        ? edited.trimTo(start, end).copyWith(outputTime: false)
        : edited.copyWith(start: start, end: end, outputTime: false);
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
    TimeMap map, {
    _LayerChange change = _LayerChange.ordinary,
    _RippleBase? from,
  }) {
    if (identical(map, timeMap) || !next.any((l) => l.outputTime)) {
      return identical(next, layers) ? layers : List.unmodifiable(next);
    }
    // Recalculate every drag from pointer-down, so clamping in an
    // intermediate frame cannot permanently shorten a layer.
    final movingGroup = change == _LayerChange.moveGroup
        ? selected?.groupId
        : null;
    final origin = from ?? _gesture?.timeline;
    final original = origin?.layers;
    final previous = {
      for (final layer in original ?? layers)
        if (layer.outputTime) layer.id: layer,
    };
    final ripple = _OutputRipple(
      before: origin?.map ?? timeMap,
      after: map,
      duration: duration,
    );
    return List.unmodifiable([
      for (final layer in next)
        if (previous[layer.id] case final old?
            when layer.outputTime &&
                (movingGroup == null || layer.groupId != movingGroup))
          // Rolling a pause changes the footage under independent layers.
          // Only the end of a shorter result can cut them.
          change == _LayerChange.rollPause
              ? _fitOutput(old, ripple.limit)
              : ripple.move(original == null ? layer : old)
        else
          layer,
    ]);
  }

  /// Select [id] after applying the edit. A group selection stays with
  /// its members, and duplicating the group selects the whole copy.
  void _change(
    List<Caption> next,
    int? id, {
    Object? coalesceKey,
    _LayerChange change = _LayerChange.ordinary,
    Map<(int, int), Duration>? beepOffsets,
  }) {
    if (!ready) return;
    final before = _current;
    final held = groupSelected ? selected?.groupId : null;
    final map = timeMap.withLayers(next);
    final trial = change == _LayerChange.adjustTime ? _timeTrial(id!) : null;
    final changed = _ripple(next, map, change: change, from: trial?.origin);
    final target = changed.where((l) => l.id == id).firstOrNull;
    final group = target?.groupId;
    // No change moves a censor beep onto the video clock or adds one there.
    // Only a beep that an earlier build saved there keeps that clock.
    assert(() {
      final previous = {for (final layer in before.layers) layer.id: layer};
      return changed.every(
        (l) =>
            !l.outputTime ||
            !l.followsFootage ||
            (previous[l.id]?.outputTime ?? false),
      );
    }(), 'A censor beep must stay on the recording clock');
    _publish(
      _Snapshot(
        layers: changed,
        map: map,
        selection: (
          id: id,
          span: target?.outputTime == true || id != before.selection.id
              ? 0
              : before.selection.span,
          group:
              group != null &&
              (change == _LayerChange.duplicateGroup || group == held),
        ),
        crop: before.crop,
        sourceMuted: sourceMuted,
        trial: trial,
        beepOffsets: beepOffsets == null || beepOffsets.isEmpty
            ? before.beepOffsets
            : {...before.beepOffsets, ...beepOffsets},
      ),
      coalesceKey,
    );
  }

  /// Publish a whole edit once. During a gesture only its last state
  /// enters history and the write queue, on release.
  void _publish(_Snapshot next, Object? coalesceKey) {
    final before = _current;
    _install(next);
    if (_gesture == null) {
      _commit(
        before,
        merge:
            _coalesces(coalesceKey) && before.selection.id == next.selection.id,
      );
    }
    notifyListeners();
  }

  /// Quick repeats of one keyboard step share an undo entry.
  bool _coalesces(Object? key) {
    final previous = _coalesce;
    final now = DateTime.now();
    _coalesce = key == null ? null : (key: key, at: now);
    return previous != null &&
        previous.key == key &&
        now.difference(previous.at) < const Duration(milliseconds: 700);
  }

  void _commit(_Snapshot before, {bool merge = false}) {
    _revision++;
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

  /// Returning the pointer to the picked bar restores even the bindings
  /// that its visible interval cannot express. The pointer can move again.
  void restoreGestureOrigin() {
    final before = _gesture;
    if (before == null || identical(before, _current)) return;
    _install(before);
    notifyListeners();
  }

  void endGesture() {
    final before = _gesture;
    _gesture = null;
    if (before == null || identical(before, _current)) return;
    if (before.framing == framing &&
        before.sourceMuted == sourceMuted &&
        listEquals(before.layers, layers)) {
      // Returning to the starting point also restores the previous trial
      // and beep offsets. No project change enters history.
      _install(before);
      return;
    }
    _commit(before);
    notifyListeners();
  }

  void cancelGesture() {
    final before = _gesture;
    if (before == null) return;
    _gesture = null;
    if (_current != before) _revision++;
    _install(before);
    notifyListeners();
  }

  void undo() => _restore(_undo, _redo);
  void redo() => _restore(_redo, _undo);

  void _restore(List<_Snapshot> from, List<_Snapshot> to) {
    endGesture();
    if (from.isEmpty || !ready) return;
    _coalesce = null;
    _revision++;
    to.add(_current);
    _install(from.removeLast());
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
    try {
      project.checkReadable(_video!);
    } on FormatException catch (error) {
      // A bug in an edit then costs the latest changes, not the project.
      _unreadable = true;
      onFailure?.call(UnreadableEditFailure(error));
      return;
    }
    _unreadable = false;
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
