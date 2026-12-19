import 'dart:ui';

import '../effects/effect_kind.dart';
import '../sounds/sound_source.dart';
import '../stickers/sticker_pack.dart';
import '../text/caption.dart';
import '../time/time_edit.dart';
import '../time/time_map.dart';

typedef PresetPlacement = ({
  Duration at,
  bool shifted,
  List<Caption> layers,
  List<Caption> shortened,
  List<Caption> omitted,
});

/// A recipe contains ordinary editable layers. Its first event is at zero
/// and its local IDs are replaced each time it is added to a recording.
final class FunPreset {
  FunPreset({
    required this.id,
    required this.name,
    required List<Caption> layers,
    this.custom = false,
  }) : layers = List.unmodifiable(layers),
       duration = _sourceLength(layers);

  final String id;
  final String name;
  final bool custom;
  final List<Caption> layers;

  /// Timed recipes reserve source time. Independent overlays inside the
  /// edited interval already fit and only their overhang needs extra input.
  final Duration duration;
  bool get hasTime => layers.any((l) => l.isTime);
  Duration get outputDuration => editedLength(duration, layers);

  static Duration _sourceLength(List<Caption> layers) {
    var source = Duration.zero;
    var result = Duration.zero;
    for (final layer in layers) {
      if (layer.outputTime) {
        if (layer.end > result) result = layer.end;
      } else if (layer.end > source) {
        source = layer.end;
      }
    }
    final extra = result - editedLength(source, layers);
    return extra.isNegative ? source : source + extra;
  }

  /// Fit the whole recipe on the source clock. If even the entire selection
  /// is too short, report every affected member before the editor can commit.
  ///
  /// A timed recipe also fits between the [timeEdits] already in the clip,
  /// like a single time edit: it moves earlier or is shortened to end before
  /// the next one. When [at] lies inside a time edit the editor reports it.
  PresetPlacement place({
    required Duration at,
    required Duration start,
    required Duration end,
    TimeMap? timeline,
    Iterable<Caption> timeEdits = const [],
  }) {
    if (end <= start || !Caption.validTimeTrack(layers)) {
      throw const FormatException('Invalid preset or selection');
    }
    if (hasTime) {
      var floor = start, limit = end;
      var inside = false;
      for (final other in timeEdits) {
        if (!other.isTime) continue;
        if (other.end <= at) {
          if (other.end > floor) floor = other.end;
        } else if (other.start >= at) {
          if (other.start < limit) limit = other.start;
        } else {
          inside = true;
        }
      }
      if (!inside && floor < limit) {
        start = floor;
        end = limit;
      }
    }
    final requested = at < start
        ? start
        : at > end
        ? end
        : at;
    final latest = end - duration;
    final origin = latest < start
        ? start
        : requested > latest
        ? latest
        : requested;
    final placed = <Caption>[], shortened = <Caption>[], omitted = <Caption>[];
    // Plain presets already receive output coordinates from the editor.
    final outputOrigin = hasTime
        ? timeline?.timelinePosition(origin) ?? origin
        : origin;
    late final available = end - origin;
    late final outputEnd = hasTime
        ? (timeline?.timelineEnd ?? end) +
              TimeMap(
                layers: layers,
                start: Duration.zero,
                end: available,
                // Only the length of the recipe's own edits is read here.
                sourceFrame: timeline?.sourceFrame ?? Duration.zero,
              ).duration -
              available
        : end;
    for (final member in layers) {
      Caption.fromJson(member.toJson());
      final base = member.outputTime ? outputOrigin : origin;
      final limit = member.outputTime ? outputEnd : end;
      final from = base + member.start;
      final to = base + member.end;
      if (from >= limit) {
        omitted.add(member);
        continue;
      }
      final layer = member.copyWith(start: from, end: to);
      if (to > limit) {
        shortened.add(member);
        placed.add(layer.trimTo(from, limit));
      } else {
        placed.add(layer);
      }
    }
    if (placed.isEmpty) throw const FormatException('Empty preset');
    return (
      at: outputOrigin,
      shifted: origin != requested,
      layers: List.unmodifiable(placed),
      shortened: List.unmodifiable(shortened),
      omitted: List.unmodifiable(omitted),
    );
  }

  static Duration editedLength(Duration source, Iterable<Caption> items) {
    var result = source;
    for (final layer in items) {
      if (!layer.isTime || layer.bypassed) continue;
      final span = layer.end - layer.start;
      result += layer.timing!.outputDuration(span) - span;
    }
    return result;
  }

  /// Use the actual length of each local sound. Visuals remain available if
  /// the sound library could not be opened.
  static List<FunPreset> builtIns(Map<String, SoundSource> sounds) {
    Caption? sound(String id, int at, {double gain = .85, double duck = .4}) {
      final source = sounds[id];
      if (source == null) return null;
      return Caption(
        id: 0,
        text: source.label,
        start: _ms(at),
        end: _ms(at) + source.duration,
        soundId: id,
        soundDuration: source.duration,
        gain: gain,
        duck: duck,
      );
    }

    return [
      _recipe('bruh', 'Bruh', [
        _fx(EffectKind.punchZoom, 0, 600, .78),
        _fx(EffectKind.blackAndWhite, 150, 1600, .85),
        _sticker('bruh', 120, 1600, .5, .69, .38),
        sound('bass', 80, duck: .6),
      ]),
      _recipe('critical-hit', 'Critical Hit', [
        _fx(EffectKind.impact, 0, 470, .85),
        _fx(EffectKind.comicBook, 0, 1050, .6),
        _sticker('bolt', 0, 750, .74, .37, .24),
        _text(
          'CRITICAL HIT!',
          60,
          1180,
          style: CaptionPreset.comic,
          tilt: -.05,
        ),
        sound('punch', 0),
        sound('coin', 340, gain: .6),
      ]),
      _recipe('wtf', 'WTF?!', [
        _fx(EffectKind.fisheye, 0, 1250, .8),
        _fx(EffectKind.shake, 0, 580, .7),
        _sticker('huh', 130, 1400, .77, .31, .25),
        _text('WTF?!', 0, 1450, size: 104, motion: CaptionMotion.shake),
        sound('huh', 40),
      ]),
      _recipe('mission-failed', 'Mission Failed', [
        _fx(EffectKind.blackFlash, 0, 400, .72),
        _fx(EffectKind.dramaticRed, 0, 2350, .65),
        _text(
          'MISSION FAILED',
          210,
          2250,
          y: .44,
          size: 74,
          style: CaptionPreset.studio,
          motion: CaptionMotion.fade,
        ),
        _text(
          'Retry?',
          940,
          2250,
          y: .68,
          size: 52,
          style: CaptionPreset.clean,
        ),
        sound('gameover', 190, duck: .65),
      ]),
      _recipe('sus', 'Sus', [
        _fx(EffectKind.smoothZoom, 0, 2100, .68),
        _sticker('pointer', 480, 1950, .29, .38, .24),
        _text(
          'A little sus...',
          760,
          2100,
          style: CaptionPreset.clean,
          motion: CaptionMotion.slide,
        ),
        sound('riser', 0, gain: .52),
        sound('squeak', 1430, gain: .7),
      ]),
      _recipe('gigachad', 'Gigachad', [
        _fx(EffectKind.blackAndWhite, 0, 2350, 1),
        _fx(EffectKind.smoothZoom, 0, 2350, .32),
        _sticker(
          'crown',
          260,
          2250,
          .5,
          .28,
          .24,
          motion: CaptionMotion.bounce,
        ),
        _text('GIGACHAD', 580, 2350, size: 88, motion: CaptionMotion.fade),
        sound('cinematic', 0, duck: .52),
      ]),
      _recipe('emotional-damage', 'Emotional Damage', [
        _fx(EffectKind.punchZoom, 0, 560, .55),
        _fx(EffectKind.blackAndWhite, 420, 2380, .95),
        _text('EMOTIONAL', 0, 2350, y: .27),
        _text(
          'DAMAGE',
          460,
          2350,
          size: 96,
          color: _coral,
          motion: CaptionMotion.shake,
        ),
        sound('crack', 0),
        sound('glass', 460, gain: .65, duck: .62),
      ]),
      _recipe('victory', 'Victory', [
        _fx(EffectKind.neonGlow, 0, 2600, .48),
        _sticker('gg', 160, 2430, .5, .3, .31, motion: CaptionMotion.bounce),
        _text('VICTORY', 280, 2600, size: 92, style: CaptionPreset.comic),
        sound('levelup', 0),
        sound('cheer', 200, gain: .45, duck: .25),
      ]),
      _recipe('record-scratch', 'Record Scratch', [
        _fx(EffectKind.vhs, 0, 1920, .65),
        _fx(EffectKind.rgbSplit, 0, 300, .56),
        _text(
          'Yep. That’s me.',
          500,
          1920,
          style: CaptionPreset.clean,
          motion: CaptionMotion.fade,
        ),
        sound('scratch', 0, duck: .74),
      ]),
      _recipe('plot-twist', 'Plot Twist', [
        _fx(EffectKind.spin, 0, 710, 1),
        _fx(EffectKind.screenFlip, 710, 1730, 1),
        _text(
          'PLOT TWIST',
          640,
          1730,
          y: .53,
          style: CaptionPreset.comic,
          tilt: .045,
        ),
        sound('swoop', 0),
        sound('gasp', 660),
      ]),
      _recipe('tiny-win', 'Tiny Win', [
        _fx(EffectKind.punchZoom, 0, 500, .23),
        _sticker('comet', 0, 1020, .71, .27, .25, motion: CaptionMotion.slide),
        _text(
          '+1 CONFIDENCE',
          120,
          1570,
          size: 64,
          style: CaptionPreset.neon,
          motion: CaptionMotion.bounce,
        ),
        sound('bonus', 120),
      ]),
      _recipe('nope', 'Nope', [
        _fx(EffectKind.blackFlash, 0, 340, .6),
        _sticker('nope', 0, 1110, .5, .56, .44, motion: CaptionMotion.shake),
        sound('nope', 40, duck: .6),
      ]),
      _recipe('panic-mode', 'Panic Mode', [
        _fx(EffectKind.earthquake, 0, 1450, .62),
        _fx(EffectKind.dramaticRed, 0, 1620, .43),
        _sticker('panic', 0, 1570, .73, .32, .27),
        _text('DON’T PANIC', 60, 820, style: CaptionPreset.studio),
        _text('PANIC!', 820, 1650, size: 97, motion: CaptionMotion.shake),
        sound('uhoh', 0),
        sound('bonk', 820),
      ]),
      _recipe('clutch', 'Clutch', [
        _fx(EffectKind.smoothZoom, 0, 1610, .42),
        _fx(EffectKind.impact, 1610, 2070, .7),
        _text(
          '1 HP',
          0,
          1610,
          y: .28,
          color: _coral,
          motion: CaptionMotion.fade,
        ),
        _text('CLUTCH!', 1610, 2710, style: CaptionPreset.comic, tilt: -.04),
        sound('drumroll', 0, gain: .62),
        sound('powerup', 1610),
      ]),
      _recipe('error-404', 'Error 404', [
        _fx(EffectKind.digitalGlitch, 0, 650, .75),
        _fx(EffectKind.pixelate, 440, 1820, .38),
        _text('ERROR 404', 140, 1820, y: .42, style: CaptionPreset.neon),
        _text(
          'Skill not found',
          540,
          1820,
          y: .67,
          size: 55,
          style: CaptionPreset.studio,
        ),
        sound('glitch', 0),
        sound('robot', 550, gain: .6),
      ]),
      _recipe('one-more-try', 'One More Try', [
        _fx(EffectKind.vhs, 0, 890, .87),
        _sticker('gamepad', 750, 2260, .5, .31, .28),
        _text(
          'ONE MORE TRY',
          920,
          2260,
          style: CaptionPreset.studio,
          motion: CaptionMotion.slide,
        ),
        sound('rewind', 0),
        sound('checkpoint', 910),
      ]),
      _recipe('awkward-silence', 'Awkward Silence', [
        _fx(EffectKind.smoothZoom, 0, 2390, .29),
        _text('...', 530, 1370, y: .33, style: CaptionPreset.clean),
        _text(
          'Anyone?',
          1490,
          2380,
          style: CaptionPreset.clean,
          motion: CaptionMotion.fade,
        ),
        sound('crickets', 110, gain: .72, duck: .92),
      ]),
      _recipe('pam-approved', 'Pam Approved', [
        _fx(EffectKind.neonGlow, 0, 1780, .34),
        _sticker('pam', 0, 1810, .5, .36, .33, motion: CaptionMotion.bounce),
        _text(
          'PAM APPROVED',
          420,
          1810,
          style: CaptionPreset.comic,
          tilt: -.04,
        ),
        sound('pop', 0),
        sound('yay', 420),
      ]),
      // These ranges are in source milliseconds. Visual events occupy the
      // same fraction of the edited interval. Sound starts follow that
      // fraction too, while their pitches and lengths stay unchanged.
      _recipe('directed-by', 'Directed by...', [
        _time(2450, TimeKind.freezeFrame, hold: 3100, mute: true),
        _fx(EffectKind.blackAndWhite, 0, 2450, 1),
        _fx(EffectKind.blackFlash, 0, 330, .85),
        _credit('Directed by', 140, 2350, y: .39, size: 51),
        _credit('Bad Decisions', 490, 2350, y: .58, size: 86),
        sound('crack', 0, gain: .55),
        sound('trombone', 200, gain: .8),
      ]),
      _recipe('wait-for-it', 'Wait for it', [
        _time(2150, TimeKind.speedRamp, speed: 1.15, endSpeed: .25),
        _fx(EffectKind.smoothZoom, 0, 1720, .35),
        _fx(EffectKind.impact, 1720, 2150, .66),
        _text(
          'WAIT FOR IT...',
          0,
          1610,
          y: .27,
          size: 64,
          motion: CaptionMotion.fade,
        ),
        _text('THERE!', 1720, 2150, style: CaptionPreset.comic),
        sound('drumroll', 0, gain: .6),
        sound('whoosh', 1500),
      ]),
      _recipe('instant-replay', 'Instant Replay', [
        _time(1200, TimeKind.replay),
        _fx(EffectKind.punchZoom, 600, 1200, .8),
        _text(
          'REPLAY',
          600,
          1200,
          y: .25,
          size: 58,
          style: CaptionPreset.studio,
          motion: CaptionMotion.slide,
        ),
        sound('zip', 500, gain: .68),
      ]),
      _recipe('what-just-happened', 'What just happened?', [
        _time(900, TimeKind.replay, repeats: 3),
        _fx(EffectKind.punchZoom, 300, 600, .48),
        _fx(EffectKind.punchZoom, 600, 900, .92),
        _text('WAIT.', 0, 300),
        _text('WHAT JUST', 300, 600),
        _text('HAPPENED?!', 600, 900, style: CaptionPreset.comic, tilt: -.04),
        _sticker('huh', 600, 900, .74, .28, .23),
        sound('pop', 0, gain: .42),
        sound('pop', 300, gain: .62),
        sound('pop', 600),
      ]),
      _recipe('to-be-continued', 'To Be Continued', [
        _time(2250, TimeKind.freezeFrame, hold: 3000, mute: true),
        _fx(EffectKind.blackAndWhite, 0, 2250, .83),
        _fx(EffectKind.vhs, 0, 2250, .31),
        _text(
          'TO BE CONTINUED',
          260,
          2250,
          size: 62,
          y: .66,
          style: CaptionPreset.studio,
          motion: CaptionMotion.slide,
          color: const Color(0xffffd145),
        ),
        sound('bass', 0, gain: .62),
        sound('gameover', 530),
      ]),
      _recipe('reverse-card', 'Reverse Card', [
        _time(1250, TimeKind.reverse, mute: true),
        _fx(EffectKind.screenFlip, 0, 1250, 1),
        _text('YOUR TURN', 260, 1250, style: CaptionPreset.comic, tilt: .04),
        sound('rewind', 0),
        sound('bonk', 800),
      ]),
      _recipe('out-and-back', 'Out and Back', [
        _time(540, TimeKind.boomerang),
        _fx(EffectKind.rgbSplit, 180, 360, .4),
        _text('OUT', 0, 180),
        _text('BACK', 180, 360),
        _text('AGAIN!', 360, 540, style: CaptionPreset.neon),
        sound('zip', 180),
        sound('pop', 300, gain: .55),
      ]),
      _recipe('lag-spike', 'Lag Spike', [
        _time(360, TimeKind.stutter, repeats: 4),
        _fx(EffectKind.digitalGlitch, 0, 360, .7),
        _text(
          '999 ms',
          0,
          360,
          y: .26,
          size: 62,
          style: CaptionPreset.studio,
          color: _coral,
          motion: CaptionMotion.shake,
        ),
        sound('zip', 0, gain: .58),
      ]),
      _recipe('speedrun', 'Speedrun', [
        _time(3600, TimeKind.speedUp, speed: 3),
        _fx(EffectKind.neonGlow, 0, 3600, .29),
        _sticker('comet', 0, 2970, .73, .3, .25, motion: CaptionMotion.slide),
        _text('NEW RECORD', 1250, 3600, style: CaptionPreset.comic),
        sound('powerup', 0, gain: .56),
        sound('bonus', 1300, gain: .64),
      ]),
      _recipe('slow-clap', 'Slow Clap', [
        _time(2400, TimeKind.slowMotion, speed: .68),
        _fx(EffectKind.smoothZoom, 0, 2400, .35),
        _text(
          'A for effort.',
          570,
          2280,
          style: CaptionPreset.clean,
          motion: CaptionMotion.fade,
        ),
        _sticker('pam', 920, 2210, .73, .34, .24),
        sound('applause', 100, gain: .64),
      ]),
      _recipe('exhibit-a', 'Exhibit A', [
        _time(1250, TimeKind.freezeFrame, hold: 2100, mute: true),
        _fx(EffectKind.punchZoom, 0, 500, .3),
        _sticker('pointer', 250, 1250, .29, .4, .26),
        _text('EXHIBIT A', 0, 1250, style: CaptionPreset.studio),
        sound('crack', 0),
        sound('checkpoint', 260, gain: .63),
      ]),
      _recipe('memory-lane', 'Memory Lane', [
        _time(1850, TimeKind.reverse, mute: true),
        _fx(EffectKind.vhs, 0, 1850, .61),
        _fx(EffectKind.blackAndWhite, 0, 1850, .52),
        _credit('A few seconds earlier', 240, 1810, y: .68, size: 57),
        sound('rewind', 0, gain: .6),
        sound('swoop', 870, gain: .48),
      ]),
      _recipe('buffering', 'Buffering', [
        _time(250, TimeKind.stutter, repeats: 8, mute: true),
        _fx(EffectKind.pixelate, 0, 250, .37),
        _text('Loading  1%', 0, 75, style: CaptionPreset.clean),
        _text('Loading  2%', 75, 150, style: CaptionPreset.clean),
        _text('Loading  1%', 150, 250, style: CaptionPreset.clean),
        sound('pop', 0, gain: .52),
      ]),
      _recipe('zero-to-hero', 'Zero to Hero', [
        _time(2700, TimeKind.speedRamp, speed: .25, endSpeed: 2.75),
        _fx(EffectKind.neonGlow, 1180, 2700, .55),
        _text('ZERO', 0, 1120),
        _text('HERO', 1180, 2700, size: 100, style: CaptionPreset.comic),
        _sticker(
          'crown',
          1180,
          2700,
          .5,
          .31,
          .26,
          motion: CaptionMotion.bounce,
        ),
        sound('swoop', 0, gain: .55),
        sound('levelup', 1150),
      ]),
      _recipe('final-boss', 'Final Boss', [
        _time(2300, TimeKind.slowMotion, speed: .72),
        _fx(EffectKind.dramaticRed, 0, 2300, .47),
        _fx(EffectKind.shake, 230, 710, .38),
        _text(
          'FINAL BOSS',
          230,
          2180,
          style: CaptionPreset.studio,
          motion: CaptionMotion.slide,
        ),
        sound('cinematic', 0, duck: .64),
      ]),
      _recipe('double-take', 'Double Take', [
        _time(1050, TimeKind.boomerang),
        _fx(EffectKind.fisheye, 350, 700, .85),
        _fx(EffectKind.smoothZoom, 700, 1050, .45),
        _text('Did I just...', 0, 350, style: CaptionPreset.clean),
        _text('I DID.', 700, 1050, style: CaptionPreset.comic),
        sound('huh', 350),
        sound('pop', 700),
      ]),
    ];
  }
}

const _coral = Color(0xffff5776);
Duration _ms(int value) => Duration(milliseconds: value);

Caption _time(
  int end,
  TimeKind kind, {
  double? speed,
  double? endSpeed,
  int? hold,
  int? repeats,
  bool mute = false,
}) => Caption(
  id: 0,
  text: kind.label,
  start: Duration.zero,
  end: _ms(end),
  timing: TimeEdit.defaults(kind).copyWith(
    speed: speed,
    endSpeed: endSpeed ?? speed,
    hold: hold == null ? null : _ms(hold),
    repeats: repeats,
    muteAudio: mute,
  ),
);

Caption _credit(
  String line,
  int start,
  int end, {
  required double y,
  required double size,
}) => _text(
  line,
  start,
  end,
  y: y,
  size: size,
  motion: CaptionMotion.fade,
).copyWith(font: CaptionFont.serif, italic: true, bold: false, strokeWidth: 3);

FunPreset _recipe(String id, String name, List<Caption?> layers) {
  final items = Caption.ordered(layers.nonNulls.toList());
  return FunPreset(
    id: id,
    name: name,
    layers: [
      for (final (index, item) in items.indexed) item.copyWith(id: index + 1),
    ],
  );
}

Caption _fx(EffectKind kind, int start, int end, double intensity) => Caption(
  id: 0,
  text: kind.label,
  start: _ms(start),
  end: _ms(end),
  effect: kind,
  intensity: intensity,
);

Caption _sticker(
  String id,
  int start,
  int end,
  double x,
  double y,
  double width, {
  CaptionMotion motion = CaptionMotion.pop,
}) => Caption(
  id: 0,
  text: stickerPack.firstWhere((s) => s.id == id).label,
  stickerId: id,
  start: _ms(start),
  end: _ms(end),
  x: x,
  y: y,
  width: width,
  entrance: motion,
  exit: CaptionMotion.fade,
  motionDuration: _ms(220),
);

Caption _text(
  String line,
  int start,
  int end, {
  CaptionPreset style = CaptionPreset.meme,
  CaptionMotion motion = CaptionMotion.pop,
  double y = .71,
  double size = 76,
  double tilt = 0,
  Color? color,
}) => Caption(
  id: 0,
  text: line,
  start: _ms(start),
  end: _ms(end),
  y: y,
  width: motion == CaptionMotion.shake ? .78 : .84,
  angle: tilt,
  fontSize: size,
  entrance: motion,
  exit: CaptionMotion.fade,
  motionDuration: _ms(170),
).applyPreset(style).copyWith(color: color);
