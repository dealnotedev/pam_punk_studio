import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/widgets.dart' show StringCharacters, immutable;
import 'package:pam_punk_ui/pam_punk_ui.dart';

import '../effects/effect_kind.dart';
import '../sounds/sound_source.dart';
import '../stickers/sticker_source.dart';
import '../time/time_edit.dart';

enum CaptionMotion { none, fade, slide, pop, bounce, shake, spin }

typedef MotionTransform = ({
  double opacity,
  double scale,
  double dx,
  double dy,
  double angle,
});

enum CaptionPreset { studio, meme, clean, neon, comic }

/// Remember where a cue starts if its pass is temporarily bypassed or
/// trimmed. Both offsets count from the start of the pass. [endOffset] is set
/// when the layer also ends inside that pass.
typedef OutputAnchor = ({int editId, Duration offset, Duration? endOffset});

/// Remember where a cue ends inside a temporarily bypassed or trimmed pass
/// when it starts somewhere else, for example in another hidden pass.
/// [offset] counts from the start of the pass.
///
/// The start anchor can hold an end as well. Then the anchor saved first
/// wins once its pass is back, and the other one only keeps where the end
/// went while that pass was hidden. [nested] is set when the start anchor
/// was first.
typedef OutputEndAnchor = ({int editId, Duration offset, bool nested});

/// The length and fades of a sound that the end of the video cut. Each is
/// measured like the sound's own, so the sound plays them again once the
/// video has room for it.
typedef UncutSound = ({Duration length, Duration fadeIn, Duration fadeOut});

enum CaptionFont {
  studio(Themes.fontFamily),
  sans('Arial'),
  serif('Georgia'),
  mono('Consolas');

  const CaptionFont(this.family);
  final String family;
}

/// One interval on the timeline. Text doubles as a display name for
/// stickers, effects, sounds and time edits. Position is relative to the
/// final crop and doubles as the focus point for effects.
/// Font and stroke sizes use a 1080-unit reference width at every aspect ratio.
@immutable
final class Caption {
  static const maxLength = 512;
  static const stickerWidth = .36;

  const Caption({
    required this.id,
    required this.text,
    required this.start,
    required this.end,
    this.outputTime = false,
    this.suspendedAnchor,
    this.suspendedEnd,
    this.uncut,
    this.stickerId,
    this.animateSticker = true,
    this.effect,
    this.timing,
    this.intensity = 1,
    this.bypassed = false,
    this.soundId,
    this.soundDuration = Duration.zero,
    this.soundOffset = Duration.zero,
    this.gain = 1,
    this.fadeIn = Duration.zero,
    this.fadeOut = Duration.zero,
    this.duck = .45,
    this.muted = false,
    this.groupId,
    this.groupName,
    this.flipX = false,
    this.flipY = false,
    this.x = .5,
    this.y = .5,
    this.angle = 0,
    this.width = .8,
    this.entrance = CaptionMotion.none,
    this.exit = CaptionMotion.none,
    this.motionDuration = const Duration(milliseconds: 300),
    this.font = CaptionFont.studio,
    this.preset = CaptionPreset.studio,
    this.color = const Color(0xfff7f4ff),
    this.background = const Color(0xff101126),
    this.strokeColor = const Color(0xff101126),
    this.fontSize = 76,
    this.strokeWidth = 0,
    this.opacity = 1,
    this.shadow = true,
    this.bold = true,
    this.italic = true,
    this.alignment = TextAlign.center,
  }) : assert(timing == null || !outputTime),
       assert(
         outputTime ||
             suspendedAnchor == null && suspendedEnd == null && uncut == null,
       ),
       assert(uncut == null || soundId != null),
       assert(effect == null || stickerId == null),
       assert(soundId == null || stickerId == null && effect == null),
       assert(
         timing == null ||
             soundId == null && stickerId == null && effect == null,
       ),
       assert(intensity >= 0 && intensity <= 1);

  final int id;
  final String text;
  final String? stickerId;
  final bool animateSticker;
  final EffectKind? effect;
  final TimeEdit? timing;
  final double intensity;

  /// Effects and time edits are bypassed. Hidden text and stickers stay on
  /// the timeline, but the preview, copied frames and exports skip them.
  final bool bypassed;
  final String? soundId;

  /// Both offsets and fades are measured in the original sound's time base.
  /// The clip clock uses [start] and the exclusive [end].
  final Duration soundDuration, soundOffset, fadeIn, fadeOut;
  final double gain, duck;
  final bool muted;
  final int? groupId;
  final String? groupName;
  final bool flipX, flipY;
  bool get isText => !isSticker && !isEffect && !isSound && !isTime;
  bool get isSticker => stickerId != null;
  bool get isEffect => effect != null;
  bool get isSound => soundId != null;
  bool get isCensor => soundId == SoundSource.censorId;

  /// A sound cue plays its own length from its first frame. A censor
  /// beep instead spans the footage it masks.
  bool get isCue => isSound && !isCensor;

  bool get isTime => timing != null;
  bool get isForeground => isText || isSticker;

  /// Time edits and censor beeps belong to the footage they change or
  /// mask, so they are always stored with [outputTime] false. Only a beep
  /// saved on the video clock by an earlier build of this editor keeps that
  /// clock. These are the layers that will later carry a clip reference.
  bool get followsFootage => isTime || isCensor;

  /// Give built-in reactions one full cycle when the clip has room.
  static Duration insertionDuration({
    StickerSource? sticker,
    EffectKind? effect,
  }) {
    if (effect != null) return effect.duration;
    const standard = Duration(seconds: 2);
    if (sticker == null || sticker.collection == StickerCollection.imported) {
      return standard;
    }
    return sticker.period > standard ? sticker.period : standard;
  }

  /// A pause owns one source timestamp. Its visible width comes from Hold.
  /// A saved preview range must never reserve the resumed footage.
  Caption withPauseAnchor() {
    if (timing?.kind != TimeKind.pause ||
        end - start <= TimeKind.pause.duration) {
      return this;
    }
    return copyWith(end: start + TimeKind.pause.duration);
  }

  static List<Caption> timeTrack(Iterable<Caption> layers) => [
    for (final layer in layers)
      if (layer.isTime) layer.withPauseAnchor(),
  ]..sort((a, b) => a.start.compareTo(b.start));

  /// Bypassed edits reserve their ranges so re-enabling one is always safe.
  static bool validTimeTrack(Iterable<Caption> layers) {
    var end = Duration.zero;
    for (final layer in timeTrack(layers)) {
      if (!layer.timing!.isValid ||
          layer.start < end ||
          layer.end <= layer.start) {
        return false;
      }
      end = layer.end;
    }
    return true;
  }

  /// Keep the source passes underneath the freely ordered foreground.
  /// Time edits play in source order. The other tracks keep their order.
  static List<Caption> ordered(List<Caption> layers) => [
    ...timeTrack(layers),
    ...layers.where((l) => l.isEffect),
    ...layers.where((l) => l.isSound),
    ...layers.where((l) => l.isForeground),
  ];

  /// Whether the foreground painter has anything to draw. Source effects
  /// are applied separately, underneath both text and stickers.
  bool get hasContent => isSticker || isText && text.trim().isNotEmpty;
  final Duration start;
  final Duration end;

  /// These timestamps refer to a specific occurrence in the edited result,
  /// including the leading untrimmed footage. Time edits use source positions.
  final bool outputTime;
  final OutputAnchor? suspendedAnchor;
  final OutputEndAnchor? suspendedEnd;

  /// Set only on a sound on the video clock that the end of the video cut.
  final UncutSound? uncut;
  final double x, y, angle, width;
  final CaptionMotion entrance, exit;
  final Duration motionDuration;
  final CaptionFont font;
  final CaptionPreset preset;
  final Color color, background, strokeColor;
  final double fontSize, strokeWidth, opacity;
  final bool shadow, bold, italic;
  final TextAlign alignment;

  bool visibleAt(Duration position) => position >= start && position < end;

  /// A pause belongs to its insertion point. Trimming it away removes the hold.
  bool intersectsTrim(Duration from, Duration to) =>
      start < to &&
      (timing?.kind == TimeKind.pause ? start >= from : end > from);

  // Freezing the artwork leaves entrance and exit motion on the layer clock.
  Duration stickerTimeAt(Duration position) =>
      animateSticker ? position - start : Duration.zero;

  /// The first frame after the entrance motion, where the layer is fully
  /// visible. A fade or pop at [start] would show an empty selection box.
  Duration get restPosition => entrance == CaptionMotion.none
      ? start
      : start + Duration(microseconds: motionMicroseconds);

  Duration selectionPosition(Duration playhead) =>
      visibleAt(playhead) ? playhead : restPosition;

  static final _soundId = RegExp(
    r'^(?:(?!file-)[a-z][a-z0-9_-]{0,63}|file-[a-f0-9]{64})$',
  );

  bool get validSound {
    final length = end - start;
    return isSound &&
        !isSticker &&
        !isEffect &&
        _soundId.hasMatch(soundId!) &&
        length > Duration.zero &&
        soundOffset >= Duration.zero &&
        soundDuration >= soundOffset &&
        soundDuration - soundOffset >= length &&
        fadeIn >= Duration.zero &&
        fadeIn <= length &&
        fadeOut >= Duration.zero &&
        fadeOut <= length &&
        gain >= 0 &&
        gain <= 2 &&
        duck >= 0 &&
        duck <= 1 &&
        switch (uncut) {
          null => true,
          (:final length, :final fadeIn, :final fadeOut) =>
            outputTime &&
                !isCensor &&
                length > end - start &&
                length <= soundDuration - soundOffset &&
                fadeIn >= Duration.zero &&
                fadeIn <= length &&
                fadeOut >= Duration.zero &&
                fadeOut <= length,
        };
  }

  /// A recorded cue stays fixed under the cut. The generated beep can instead
  /// fill any interval, so its source span follows the timeline handles.
  Caption trimTo(Duration from, Duration to) {
    if (!isSound) return copyWith(start: from, end: to);
    final length = to - from;
    return copyWith(
      start: from,
      end: to,
      soundDuration: isCensor ? length : soundDuration,
      soundOffset: isCensor ? Duration.zero : soundOffset + (from - start),
      fadeIn: fadeIn > length ? length : fadeIn,
      fadeOut: fadeOut > length ? length : fadeOut,
    );
  }

  /// This layer with what [before] remembers: where it sat in hidden passes
  /// and the length that the end of the video cut. Only when it starts,
  /// ends and plays its sound exactly like [before]. A step or drag that
  /// cannot move a layer, such as a cut sound against the end of the video,
  /// then changes nothing.
  Caption unmoved(Caption before) =>
      id == before.id &&
          start == before.start &&
          end == before.end &&
          outputTime == before.outputTime &&
          soundId == before.soundId &&
          soundOffset == before.soundOffset &&
          soundDuration == before.soundDuration &&
          fadeIn == before.fadeIn &&
          fadeOut == before.fadeOut
      ? copyWith(
          start: start,
          suspendedAnchor: before.suspendedAnchor,
          suspendedEnd: before.suspendedEnd,
          uncut: before.uncut,
        )
      : this;

  int get motionMicroseconds => math.min(
    motionDuration.inMicroseconds,
    (end - start).inMicroseconds ~/ 2,
  );

  static const slideOffset = .08;
  static const bounceOffset = .14;
  static const shakeOffset = .04;

  bool uses(CaptionMotion motion) => entrance == motion || exit == motion;

  /// Translation uses fractions of the output size. Rotation is in radians.
  MotionTransform motionAt(Duration position) {
    const still = (opacity: 1.0, scale: 1.0, dx: 0.0, dy: 0.0, angle: 0.0);
    final duration = motionMicroseconds;
    if (duration <= 0) return still;
    final elapsed = (position - start).inMicroseconds;
    final left = (end - position).inMicroseconds;
    final distance = math.min(elapsed, left);
    if (distance >= duration) return still;
    final f = distance.clamp(0, duration) / duration;
    final u = 1 - (1 - f) * (1 - f);
    return switch (elapsed < left ? entrance : exit) {
      CaptionMotion.none => still,
      CaptionMotion.fade => (
        opacity: u,
        scale: 1.0,
        dx: 0.0,
        dy: 0.0,
        angle: 0.0,
      ),
      CaptionMotion.slide => (
        opacity: 1.0,
        scale: 1.0,
        dx: 0.0,
        dy: slideOffset * (1 - u),
        angle: 0.0,
      ),
      CaptionMotion.pop => (
        opacity: 1.0,
        scale: .6 + .4 * u,
        dx: 0.0,
        dy: 0.0,
        angle: 0.0,
      ),
      CaptionMotion.bounce => (
        opacity: 1.0,
        scale: 1.0,
        dx: 0.0,
        dy: -bounceOffset * _bounceHeight(f),
        angle: 0.0,
      ),
      CaptionMotion.shake => (
        opacity: 1.0,
        scale: 1.0,
        dx: shakeOffset * (1 - f) * math.sin(6 * math.pi * f),
        dy: 0.0,
        angle: 0.0,
      ),
      CaptionMotion.spin => (
        opacity: 1.0,
        scale: .6 + .4 * u,
        dx: 0.0,
        dy: 0.0,
        angle: (u - 1) * 2 * math.pi,
      ),
    };
  }

  static double _bounceHeight(double t) {
    // A free fall followed by two progressively shorter rebounds.
    if (t < .5) return 1 - 4 * t * t;
    if (t < .82) return 4 * (t - .5) * (.82 - t) * 2;
    return 4 * (t - .82) * (1 - t) * 2;
  }

  /// Change typography and paint while preserving placement, timing and size.
  Caption applyPreset(CaptionPreset value) {
    final base = copyWith(
      preset: value,
      font: CaptionFont.studio,
      color: const Color(0xfff7f4ff),
      background: const Color(0xff101126),
      strokeColor: const Color(0xff101126),
      strokeWidth: 0,
      bold: true,
      italic: true,
      shadow: true,
    );
    const clear = Color(0x00000000);
    return switch (value) {
      CaptionPreset.studio => base,
      CaptionPreset.meme => base.copyWith(
        font: CaptionFont.sans,
        color: const Color(0xffffffff),
        background: clear,
        strokeColor: const Color(0xff000000),
        strokeWidth: 7,
        italic: false,
      ),
      CaptionPreset.clean => base.copyWith(
        font: CaptionFont.sans,
        background: const Color(0xb3101126),
        italic: false,
        bold: false,
        shadow: false,
      ),
      CaptionPreset.neon => base.copyWith(
        color: const Color(0xff56e6ff),
        background: clear,
        italic: false,
      ),
      CaptionPreset.comic => base.copyWith(
        color: const Color(0xff101126),
        background: const Color(0xffd6fa58),
        shadow: false,
      ),
    };
  }

  Caption copyWith({
    int? id,
    String? text,
    EffectKind? effect,
    TimeEdit? timing,
    double? intensity,
    bool? bypassed,
    String? soundId,
    Duration? soundDuration,
    Duration? soundOffset,
    double? gain,
    Duration? fadeIn,
    Duration? fadeOut,
    double? duck,
    bool? muted,
    int? groupId,
    String? groupName,
    bool clearGroup = false,
    bool? flipX,
    bool? flipY,
    bool? animateSticker,
    Duration? start,
    Duration? end,
    bool? outputTime,
    OutputAnchor? suspendedAnchor,
    OutputEndAnchor? suspendedEnd,
    UncutSound? uncut,
    double? x,
    double? y,
    double? angle,
    double? width,
    CaptionMotion? entrance,
    CaptionMotion? exit,
    Duration? motionDuration,
    CaptionFont? font,
    CaptionPreset? preset,
    Color? color,
    Color? background,
    Color? strokeColor,
    double? fontSize,
    double? strokeWidth,
    double? opacity,
    bool? shadow,
    bool? bold,
    bool? italic,
    TextAlign? alignment,
  }) {
    // Moving or duplicating the layer explicitly detaches it from a hidden
    // pass and from the length the end of the video cut. This also keeps
    // project IDs out of saved presets.
    final attached =
        id == null && start == null && end == null && outputTime != false;
    // A new fade, source trim or sound replaces what the cut remembered.
    final sameSound =
        fadeIn == null &&
        fadeOut == null &&
        soundId == null &&
        soundOffset == null &&
        soundDuration == null;
    return Caption(
      id: id ?? this.id,
      text: text ?? timing?.kind.label ?? effect?.label ?? this.text,
      stickerId: stickerId,
      animateSticker: animateSticker ?? this.animateSticker,
      effect: effect ?? this.effect,
      timing: timing ?? this.timing,
      intensity: intensity ?? this.intensity,
      bypassed: bypassed ?? this.bypassed,
      soundId: soundId ?? this.soundId,
      soundDuration: soundDuration ?? this.soundDuration,
      soundOffset: soundOffset ?? this.soundOffset,
      gain: gain ?? this.gain,
      fadeIn: fadeIn ?? this.fadeIn,
      fadeOut: fadeOut ?? this.fadeOut,
      duck: duck ?? this.duck,
      muted: muted ?? this.muted,
      groupId: clearGroup ? null : groupId ?? this.groupId,
      groupName: clearGroup ? null : groupName ?? this.groupName,
      flipX: flipX ?? this.flipX,
      flipY: flipY ?? this.flipY,
      start: start ?? this.start,
      end: end ?? this.end,
      outputTime: outputTime ?? this.outputTime,
      suspendedAnchor:
          suspendedAnchor ?? (attached ? this.suspendedAnchor : null),
      suspendedEnd: suspendedEnd ?? (attached ? this.suspendedEnd : null),
      uncut: uncut ?? (attached && sameSound ? this.uncut : null),
      x: x ?? this.x,
      y: y ?? this.y,
      angle: angle ?? this.angle,
      width: width ?? this.width,
      entrance: entrance ?? this.entrance,
      exit: exit ?? this.exit,
      motionDuration: motionDuration ?? this.motionDuration,
      font: font ?? this.font,
      preset: preset ?? this.preset,
      color: color ?? this.color,
      background: background ?? this.background,
      strokeColor: strokeColor ?? this.strokeColor,
      fontSize: fontSize ?? this.fontSize,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      opacity: opacity ?? this.opacity,
      shadow: shadow ?? this.shadow,
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      alignment: alignment ?? this.alignment,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    if (isSticker) ...{
      'stickerId': stickerId,
      'animateSticker': animateSticker,
      'flipX': flipX,
      'flipY': flipY,
    },
    if (effect case final kind?) ...{
      'effect': kind.name,
      'intensity': intensity,
    },
    if (timing case final edit?) 'timing': edit.toJson(),
    // Visible text and stickers keep the format older versions wrote.
    if (isEffect || isTime || isForeground && bypassed) 'bypassed': bypassed,
    if (isSound) ...{
      'soundId': soundId,
      'soundDurationUs': soundDuration.inMicroseconds,
      'soundOffsetUs': soundOffset.inMicroseconds,
      'gain': gain,
      'fadeInUs': fadeIn.inMicroseconds,
      'fadeOutUs': fadeOut.inMicroseconds,
      'duck': duck,
      'muted': muted,
      if (uncut case final full?)
        'uncut': {
          'lengthUs': full.length.inMicroseconds,
          'fadeInUs': full.fadeIn.inMicroseconds,
          'fadeOutUs': full.fadeOut.inMicroseconds,
        },
    },
    if (groupId != null) ...{'groupId': groupId, 'groupName': groupName},
    'startUs': start.inMicroseconds,
    'endUs': end.inMicroseconds,
    if (outputTime) 'outputTime': true,
    if (suspendedAnchor case final anchor?)
      'suspendedAnchor': {
        'id': anchor.editId,
        'offsetUs': anchor.offset.inMicroseconds,
        if (anchor.endOffset case final end?) 'endOffsetUs': end.inMicroseconds,
      }
    // An end anchor alone keeps the form of earlier builds, a start anchor
    // before the pass, so they still restore the end.
    else if (suspendedEnd case (:final editId, :final offset, nested: _))
      'suspendedAnchor': {
        'id': editId,
        'offsetUs': -1,
        'endOffsetUs': offset.inMicroseconds,
      },
    if (suspendedEnd case final anchor? when suspendedAnchor != null)
      'suspendedEnd': {
        'id': anchor.editId,
        'offsetUs': anchor.offset.inMicroseconds,
        if (anchor.nested) 'nested': true,
      },
    'x': x,
    'y': y,
    'angle': angle,
    'width': width,
    'entrance': entrance.name,
    'exit': exit.name,
    'motionUs': motionDuration.inMicroseconds,
    'font': font.name,
    'preset': preset.name,
    'color': color.toARGB32(),
    'background': background.toARGB32(),
    'strokeColor': strokeColor.toARGB32(),
    'fontSize': fontSize,
    'strokeWidth': strokeWidth,
    'opacity': opacity,
    'shadow': shadow,
    'bold': bold,
    'italic': italic,
    'alignment': alignment.name,
  };

  factory Caption.fromJson(Map<String, dynamic> json) {
    Never invalid(String key) => throw FormatException('Invalid caption $key.');
    T field<T>(String key) {
      final value = json[key];
      return value is T ? value : invalid(key);
    }

    T choice<T extends Enum>(String key, List<T> values) =>
        values.asNameMap()[json[key]] ?? invalid(key);
    double number(String key, double min, double max) {
      final n = field<num>(key).toDouble();
      return n.isFinite && n >= min && n <= max ? n : invalid(key);
    }

    Color paint(String key) {
      final n = field<int>(key);
      return n < 0 || n > 0xffffffff ? invalid(key) : Color(n);
    }

    final start = field<int>('startUs');
    final end = field<int>('endUs');
    final motion = field<int>('motionUs');
    final text = field<String>('text');
    final sticker = json.containsKey('stickerId')
        ? field<String>('stickerId')
        : null;
    // Existing projects and custom presets used stills for these designs.
    // Other stickers, including imported animations, already played on a loop.
    const formerlyStatic = {
      'gg',
      'nope',
      'bruh',
      'huh',
      'swoop',
      'bolt',
      'comet',
      'laugh',
      'panic',
      'crown',
      'ghost',
      'gamepad',
    };
    if (sticker == null && json.containsKey('animateSticker')) {
      invalid('animateSticker');
    }
    final effect = json.containsKey('effect')
        ? choice('effect', EffectKind.values)
        : null;
    final sound = json.containsKey('soundId') ? field<String>('soundId') : null;
    final timing = json.containsKey('timing')
        ? TimeEdit.fromJson(field<Map<String, dynamic>>('timing'))
        : null;
    final outputTime =
        json.containsKey('outputTime') && field<bool>('outputTime');
    if (outputTime && timing != null) invalid('outputTime');
    OutputAnchor? anchor;
    OutputEndAnchor? endAnchor;
    if (json.containsKey('suspendedAnchor')) {
      final saved = json['suspendedAnchor'];
      if (saved case {'id': int id, 'offsetUs': int offset}
          when outputTime && id > 0) {
        // A layer that ends after the hidden pass follows the footage.
        final endOffset = switch (saved) {
          {'endOffsetUs': int end} when end > offset => Duration(
            microseconds: end,
          ),
          {'endOffsetUs': _} => invalid('suspendedAnchor'),
          _ => null,
        };
        if (offset >= 0) {
          anchor = (
            editId: id,
            offset: Duration(microseconds: offset),
            endOffset: endOffset,
          );
        } else if (endOffset != null && endOffset > Duration.zero) {
          // Earlier builds saved a layer that starts before the pass and
          // ends inside it with a negative start offset. Only its end is
          // anchored.
          endAnchor = (editId: id, offset: endOffset, nested: false);
        } else {
          invalid('suspendedAnchor');
        }
      } else {
        invalid('suspendedAnchor');
      }
    }
    if (json.containsKey('suspendedEnd')) {
      final saved = json['suspendedEnd'];
      if (saved case {'id': int id, 'offsetUs': int offset}
          when outputTime && endAnchor == null && id > 0 && offset > 0) {
        // Only an end anchor saved after the end in the start anchor is
        // nested.
        final nested = switch (saved) {
          {'nested': true} when anchor?.endOffset != null => true,
          {'nested': _} => invalid('suspendedEnd'),
          _ => false,
        };
        endAnchor = (
          editId: id,
          offset: Duration(microseconds: offset),
          nested: nested,
        );
      } else {
        invalid('suspendedEnd');
      }
    }
    UncutSound? uncut;
    if (json.containsKey('uncut')) {
      // The reader's sound rules check the values below.
      if (json['uncut']
          case {
            'lengthUs': int length,
            'fadeInUs': int fadeIn,
            'fadeOutUs': int fadeOut,
          }
          when sound != null && outputTime) {
        uncut = (
          length: Duration(microseconds: length),
          fadeIn: Duration(microseconds: fadeIn),
          fadeOut: Duration(microseconds: fadeOut),
        );
      } else {
        invalid('uncut');
      }
    }
    if (timing != null &&
        (effect != null || sound != null || sticker != null)) {
      invalid('timing');
    }
    if (effect != null && sticker != null) invalid('effect');
    if (sound != null && (sticker != null || effect != null)) {
      invalid('soundId');
    }
    if (sound == null &&
        (json.containsKey('soundDurationUs') ||
            json.containsKey('soundOffsetUs'))) {
      invalid('soundId');
    }
    final grouped =
        json.containsKey('groupId') || json.containsKey('groupName');
    final group = grouped ? field<int>('groupId') : null;
    final name = grouped ? field<String>('groupName') : null;
    if (group != null && group <= 0) invalid('groupId');
    if (name != null &&
        (name.trim().isEmpty || name.characters.length > maxLength)) {
      invalid('groupName');
    }
    if (sticker != null &&
        !RegExp(r'^(?:[a-z][a-z0-9_-]{0,63}|file:[0-9a-f]{64})$')
            .hasMatch(sticker)) {
      invalid('stickerId');
    }
    if (text.characters.length > maxLength) invalid('text');
    if (start < 0 || end <= start) invalid('range');
    if (motion < 0 || motion > 5000000) invalid('motion');
    Duration audioTime(String key) =>
        sound == null ? Duration.zero : Duration(microseconds: field<int>(key));
    final layer = Caption(
      id: field<int>('id'),
      text: text,
      stickerId: sticker,
      animateSticker: json.containsKey('animateSticker')
          ? field<bool>('animateSticker')
          : !formerlyStatic.contains(sticker),
      effect: effect,
      timing: timing,
      intensity: effect == null ? 1 : number('intensity', 0, 1),
      bypassed: effect != null || timing != null
          ? field<bool>('bypassed')
          : sound == null && json.containsKey('bypassed')
          ? field<bool>('bypassed')
          : false,
      soundId: sound,
      soundDuration: audioTime('soundDurationUs'),
      soundOffset: audioTime('soundOffsetUs'),
      gain: sound == null ? 1 : number('gain', 0, 2),
      fadeIn: audioTime('fadeInUs'),
      fadeOut: audioTime('fadeOutUs'),
      duck: sound == null ? .45 : number('duck', 0, 1),
      muted: sound != null && field<bool>('muted'),
      groupId: group,
      groupName: name,
      flipX: sticker != null && field<bool>('flipX'),
      flipY: sticker != null && field<bool>('flipY'),
      start: Duration(microseconds: start),
      end: Duration(microseconds: end),
      outputTime: outputTime,
      suspendedAnchor: anchor,
      suspendedEnd: endAnchor,
      uncut: uncut,
      x: number('x', 0, 1),
      y: number('y', 0, 1),
      angle: number('angle', -2 * math.pi, 2 * math.pi),
      width: number('width', sticker == null ? .1 : .05, 1),
      entrance: choice('entrance', CaptionMotion.values),
      exit: choice('exit', CaptionMotion.values),
      motionDuration: Duration(microseconds: motion),
      font: choice('font', CaptionFont.values),
      preset: choice('preset', CaptionPreset.values),
      color: paint('color'),
      background: paint('background'),
      strokeColor: paint('strokeColor'),
      fontSize: number('fontSize', 14, 240),
      strokeWidth: number('strokeWidth', 0, 20),
      opacity: number('opacity', 0, 1),
      shadow: field<bool>('shadow'),
      bold: field<bool>('bold'),
      italic: field<bool>('italic'),
      alignment: choice('alignment', [
        TextAlign.left,
        TextAlign.center,
        TextAlign.right,
      ]),
    );
    if (layer.isSound && !layer.validSound) invalid('sound');
    return layer;
  }

  Record get _sound =>
      (soundId, soundDuration, soundOffset, gain, fadeIn, fadeOut, duck, muted);

  // Used to decide when the retained drawing must be recreated.
  Record get artwork => (
    stickerId,
    animateSticker,
    text,
    width,
    font,
    preset,
    color,
    background,
    strokeColor,
    fontSize,
    strokeWidth,
    shadow,
    bold,
    italic,
    alignment,
  );

  @override
  bool operator ==(Object other) =>
      identical(other, this) ||
      other is Caption &&
          other.id == id &&
          other.start == start &&
          other.end == end &&
          other.outputTime == outputTime &&
          other.suspendedAnchor == suspendedAnchor &&
          other.suspendedEnd == suspendedEnd &&
          other.uncut == uncut &&
          other.x == x &&
          other.y == y &&
          other.angle == angle &&
          other.flipX == flipX &&
          other.flipY == flipY &&
          other.effect == effect &&
          other.timing == timing &&
          other.intensity == intensity &&
          other.bypassed == bypassed &&
          other.groupId == groupId &&
          other.groupName == groupName &&
          other._sound == _sound &&
          other.entrance == entrance &&
          other.exit == exit &&
          other.motionDuration == motionDuration &&
          other.opacity == opacity &&
          other.artwork == artwork;

  @override
  int get hashCode => Object.hash(
    id,
    (start, end, outputTime, suspendedAnchor, suspendedEnd, uncut),
    x,
    y,
    angle,
    flipX,
    flipY,
    effect,
    timing,
    intensity,
    bypassed,
    groupId,
    groupName,
    _sound,
    entrance,
    exit,
    motionDuration,
    opacity,
    artwork,
  );
}
