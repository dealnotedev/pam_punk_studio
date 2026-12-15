import 'dart:ui';

import '../effects/effect_kind.dart';
import '../sounds/sound_source.dart';
import '../stickers/sticker_pack.dart';
import '../text/caption.dart';

/// A recipe contains ordinary editable layers. Its first event is at zero
/// and its local IDs are replaced each time it is added to a recording.
final class FunPreset {
  FunPreset({
    required this.id,
    required this.name,
    required List<Caption> layers,
    this.custom = false,
  }) : layers = List.unmodifiable(layers),
       duration = layers.map((l) => l.end).reduce((a, b) => a > b ? a : b);

  final String id;
  final String name;
  final bool custom;
  final List<Caption> layers;
  final Duration duration;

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
    ];
  }
}

const _coral = Color(0xffff5776);
Duration _ms(int value) => Duration(milliseconds: value);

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
