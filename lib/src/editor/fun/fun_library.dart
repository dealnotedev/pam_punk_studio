import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../library_failure.dart';
import '../sounds/sound_source.dart';
import '../text/caption.dart';
import '../time/time_edit.dart';
import '../time/time_map.dart';
import 'fun_preset.dart';

/// Only user-created recipes go on disk. Media stays in the sticker and sound
/// libraries. Saving and deleting a recipe never modifies existing clips.
final class FunLibrary {
  FunLibrary({this.directory});

  static const maxNameLength = 40;
  static final _customId = RegExp(r'^custom-[0-9a-f]{32}$');
  static final _controls = RegExp(r'[\x00-\x1f\x7f\u2028\u2029]');

  final Directory? directory;
  List<FunPreset> _builtIns = const [];
  List<FunPreset> _presets = const [];
  List<FunPreset> get presets => _presets;
  bool _ready = false;
  Future<void> _pending = Future.value();
  Future<void> get pendingWrite => _pending;

  File get _index {
    var folder = directory;
    if (folder == null) {
      final local = Platform.environment['LOCALAPPDATA'];
      if (local == null || local.isEmpty) {
        throw const FileSystemException('Local application data unavailable');
      }
      folder = Directory.fromUri(
        Directory(local).absolute.uri.resolve('Pam%20Punk%20Studio/fun/'),
      );
    }
    return File.fromUri(folder.uri.resolve('library.json'));
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _pending.then((_) => action());
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> open(Map<String, SoundSource> sounds) => _serial(() async {
    // Leave built-ins usable, but never overwrite a damaged or newer library.
    _ready = false;
    _presets = _builtIns = List.unmodifiable(FunPreset.builtIns(sounds));
    String contents;
    try {
      contents = await _index.readAsString();
    } on PathNotFoundException {
      _ready = true;
      return;
    }
    final data = jsonDecode(contents);
    if (data case {'version': int version} when version > 3) {
      throw const NewerLibraryException();
    }
    if (data case {'version': int version, 'presets': List entries}
        when version >= 1 && version <= 3) {
      final ids = <String>{};
      final loaded = <FunPreset>[];
      for (final entry in entries) {
        final preset = _read(entry);
        if (preset.hasTime && version < 2) {
          throw const FormatException('Time edit in an older Fun library');
        }
        if (!ids.add(preset.id)) {
          throw const FormatException('Duplicate Fun preset identifier');
        }
        loaded.add(preset);
      }
      _presets = List.unmodifiable([..._builtIns, ...loaded]);
      _ready = true;
    } else {
      throw const FormatException('Unsupported Fun preset library');
    }
  });

  static String _name(String input) {
    final value = input.trim();
    if (value.isEmpty ||
        value.characters.length > maxNameLength ||
        _controls.hasMatch(value)) {
      throw const FormatException('Invalid Fun preset name');
    }
    return value;
  }

  static FunPreset _read(Object? data) {
    if (data case {'id': String id, 'name': String name, 'layers': List items}
        when _customId.hasMatch(id)) {
      final layers = <Caption>[];
      for (final item in items) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('Invalid Fun preset layer');
        }
        final layer = Caption.fromJson(item);
        if (layer.id != layers.length + 1 || layer.groupId != null) {
          throw const FormatException('Invalid Fun preset layer identity');
        }
        layers.add(layer);
      }
      if (!layers.any((l) => l.start == Duration.zero)) {
        throw const FormatException('Missing Fun preset start');
      }
      if (!Caption.validTimeTrack(layers)) {
        throw const FormatException('Invalid Fun preset time intervals');
      }
      return FunPreset(id: id, name: _name(name), custom: true, layers: layers);
    }
    throw const FormatException('Invalid Fun preset');
  }

  Future<FunPreset> save(
    String name,
    List<Caption> layers, {
    TimeMap? timeline,
  }) {
    final selection = Caption.ordered(_asSeen(layers, timeline));
    return _serial(() async {
      if (!_ready) throw StateError('Fun preset library unavailable');
      if (selection.isEmpty) throw const FormatException('No layers selected');
      if (selection.any((l) => l.start.isNegative)) {
        throw const FormatException('Invalid layer start');
      }
      // Remove any shift contributed by earlier edits outside the recipe.
      // The recipe itself still owns separate source and output intervals.
      final source = selection.where((l) => !l.outputTime);
      var shift = Duration.zero;
      if (timeline != null && source.isNotEmpty) {
        final first = source
            .map((l) => l.start)
            .reduce((a, b) => a < b ? a : b);
        shift = timeline.timelinePosition(first) - first;
      }
      final start = selection
          .map((l) => l.outputTime ? l.start - shift : l.start)
          .reduce((a, b) => a < b ? a : b);
      Duration origin(Caption layer) =>
          layer.outputTime ? start + shift : start;
      final random = Random.secure();
      final token = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      // Run the same validation as a reload before writing anything.
      final preset = _read({
        'id': 'custom-$token',
        'name': name,
        'layers': [
          for (final (index, l) in selection.indexed)
            l
                .copyWith(
                  id: index + 1,
                  clearGroup: true,
                  start: l.start - origin(l),
                  end: l.end - origin(l),
                )
                .toJson(),
        ],
      });
      await _replace([preset, ..._presets.where((p) => p.custom)]);
      return preset;
    });
  }

  /// An inserted preset is one group, and its footage members spread over
  /// the whole reaction. A footage layer that is not grouped with a selected
  /// time edit follows each play instead. Save it where it was seen, one
  /// layer per play, so the preset plays the same way when it is inserted.
  /// A censor beep covers its footage in every play, grouped or not, so it
  /// stays one layer on the footage.
  static List<Caption> _asSeen(List<Caption> layers, TimeMap? timeline) {
    final groups = {
      for (final layer in layers)
        if (layer.isTime) layer.groupId,
    };
    if (timeline == null || timeline.plan == null || groups.isEmpty) {
      return layers;
    }
    return [
      for (final layer in layers)
        if (layer.followsFootage ||
            layer.outputTime ||
            layer.groupId != null && groups.contains(layer.groupId) ||
            timeline.project([layer]).isEmpty)
          layer
        else
          for (final span in timeline.timelineSpans(layer))
            span.copyWith(outputTime: true),
    ];
  }

  Future<void> delete(String id) => _serial(() async {
    if (!_ready) throw StateError('Fun preset library unavailable');
    final custom = _presets.where((p) => p.custom).toList();
    final index = custom.indexWhere((p) => p.id == id);
    if (index < 0) throw ArgumentError.value(id, 'id', 'Unknown custom preset');
    custom.removeAt(index);
    await _replace(custom);
  });

  /// Older versions would display a time edit's label as a text layer.
  /// Release 1.7.0 reads version 2 but knows neither Pause, nor layers timed
  /// on the video next to a time edit, nor hidden text and stickers, so it
  /// must refuse those recipes.
  static int _version(List<FunPreset> custom) {
    bool videoClock(FunPreset preset) =>
        preset.hasTime &&
        preset.layers.any(
          (l) => l.outputTime || l.timing?.kind == TimeKind.pause,
        );
    bool hidden(FunPreset preset) =>
        preset.layers.any((l) => l.isForeground && l.bypassed);
    if (custom.any((p) => videoClock(p) || hidden(p))) return 3;
    return custom.any((p) => p.hasTime) ? 2 : 1;
  }

  Future<void> _replace(List<FunPreset> custom) async {
    final contents = jsonEncode({
      'version': _version(custom),
      'presets': [
        for (final p in custom)
          {'id': p.id, 'name': p.name, 'layers': p.layers},
      ],
    });
    final file = _index;
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.$pid.tmp');
    try {
      await temp.writeAsString(contents, flush: true);
      await temp.rename(file.path);
      _presets = List.unmodifiable([..._builtIns, ...custom]);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}
