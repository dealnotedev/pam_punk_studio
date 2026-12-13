import '../catalog/clip_file_key.dart';
import '../catalog/clip_tags.dart';
import 'gameplay_recording_library.dart';

/// A session's selection survives rescans and edits to the open clip.
final class GalleryTagFilter {
  final _selected = <String, String>{};
  final _clips = <({GameplayRecordingClip clip, Set<String> keys})>[];
  final _untaggedClips = <GameplayRecordingClip>[];
  bool _untagged = false;
  bool _matchAll = true;
  List<ClipTagSuggestion> _suggestions = const [];
  List<GameplayRecordingClip> _results = const [];

  bool get active => _untagged || _selected.isNotEmpty;
  bool get untagged => _untagged;
  int get untaggedCount => _untaggedClips.length;
  bool get matchAll => _matchAll;
  List<String> get tags => _selected.values.toList();
  Set<String> get selectedKeys => _selected.keys.toSet();
  List<ClipTagSuggestion> get suggestions => _suggestions;
  List<GameplayRecordingClip> get results => _results;
  bool contains(String tag) => _selected.containsKey(clipTagKey(tag));

  void update(
    Map<ClipFileKey, GameplayRecordingClip> available,
    Map<ClipFileKey, List<String>> tags,
  ) {
    _clips.clear();
    _untaggedClips.clear();
    final counts = <String, ClipTagSuggestion>{};
    for (final entry in available.entries) {
      final labels = tags[entry.key];
      if (labels == null || labels.isEmpty) {
        _untaggedClips.add(entry.value);
        continue;
      }
      final keys = <String>{};
      for (final label in labels) {
        final key = clipTagKey(label);
        if (key.isEmpty || !keys.add(key)) continue;
        final previous = counts[key];
        counts[key] = (
          name: previous?.name ?? label,
          usageCount: (previous?.usageCount ?? 0) + 1,
        );
      }
      if (keys.isEmpty) {
        _untaggedClips.add(entry.value);
      } else {
        _clips.add((clip: entry.value, keys: keys));
      }
    }
    _suggestions = counts.values.toList();
    _refresh();
  }

  void toggle(String tag) {
    _untagged = false;
    final key = clipTagKey(tag);
    if (_selected.remove(key) == null) _selected[key] = tag;
    if (_selected.length < 2) _matchAll = true;
    _refresh();
  }

  void toggleUntagged() {
    _selected.clear();
    _matchAll = true;
    _untagged = !_untagged;
    _refresh();
  }

  void clear() {
    _selected.clear();
    _untagged = false;
    _matchAll = true;
    _results = const [];
  }

  void setMatchAll(bool value) {
    _matchAll = value;
    _refresh();
  }

  void _refresh() {
    if (!active) {
      _results = const [];
      return;
    }
    final results = _untagged
        ? _untaggedClips.toList()
        : [
            for (final item in _clips)
              if (_matchAll
                  ? _selected.keys.every(item.keys.contains)
                  : _selected.keys.any(item.keys.contains))
                item.clip,
          ];
    results.sort((a, b) {
      final order = b.modified.compareTo(a.modified);
      return order != 0 ? order : a.path.compareTo(b.path);
    });
    _results = results;
  }
}
