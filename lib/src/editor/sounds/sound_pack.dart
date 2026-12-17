import 'dart:math' as math;
import 'dart:typed_data';

import 'sound_source.dart';

part 'synthesis.dart';

/// Original cues. No sample files, speech engine or network access required.
List<SoundSource> buildSoundPack() {
  final sounds = <SoundSource>[];
  void cue(
    String category,
    String id,
    String label,
    int milliseconds,
    void Function(_Mix) compose, {
    double room = .12,
    double volume = 1,
  }) {
    final mix = _Mix(milliseconds, id);
    compose(mix);
    sounds.add(
      SoundSource(
        id: id,
        label: label,
        category: category,
        samples: mix.finish(room, volume),
      ),
    );
  }

  const impacts = 'Impacts';
  cue(impacts, 'boom', 'Big boom', 1400, (m) {
    m.tone(0, 1.28, 157, 1.4, end: 42, bend: 19, decay: 5);
    m.air(0, 1.24, 320, 4, end: 85, damping: .21, decay: 4);
    m.air(.002, .38, 3600, .85, end: 480, decay: 9);
    m.air(.07, .94, 780, .65, end: 180, pan: .6);
  }, room: .32);
  cue(impacts, 'slam', 'Metal slam', 650, (m) {
    m.air(0, .07, 640, 2.4);
    m.air(.06, .22, 2300, 1.4, end: 1140, damping: .25);
    for (final hz in [92.0, 155.0, 267.0, 367.0, 899.0]) {
      m.tone(.054, .55, hz, .42, decay: 7, wave: _Wave.bell);
    }
  }, room: .23);
  cue(
    impacts,
    'metalpipe',
    'Metal pipe falling',
    2900,
    (m) {
      // The hollow thud gives way to two long, inharmonic ringing tones.
      m.air(0, .63, 245, 10, end: 370, damping: .81, decay: 2.4);
      m.air(0, .62, 178, 4.2, end: 134, damping: .18, decay: 1.7);
      m.air(0, .53, 4630, 1.31, decay: 2.6);
      m.air(.013, .42, 3110, .36, end: 3650, damping: .24, decay: 1.2);
      m.tone(0, .58, 1112, .74, end: 1106, decay: 1.2);
      m.tone(0, .57, 1618, .73, end: 1612, decay: 1.6);
      m.tone(0, .47, 2096, .24, decay: 1);

      // A brighter clang as the other end lands, then a low rebound.
      m.tone(.4, .33, 2104, .49, attack: .22, decay: 0, release: .07);
      m.air(.49, .26, 5800, .48, attack: .09, decay: .8, release: .06);
      m.air(.69, .24, 246, 11, damping: .76, decay: 3.2);
      m.tone(.75, .39, 1618, .72, end: 1599, attack: .1, decay: 2.4);
      m.tone(.76, .27, 802, .31, end: 798, attack: .06, decay: 1.7);
      m.air(.775, .45, 4290, .5, damping: .26, attack: .13, decay: 1.2);

      // Each contact excites a slightly different set of resonances.
      for (final (at, gain) in [
        (.39, 1.0),
        (.69, .7),
        (.91, .71),
        (1.042, .55),
        (1.21, .49),
        (1.35, .19),
        (1.59, .14),
        (1.68, .16),
        (1.78, .085),
        (1.92, .11),
        (2.04, .058),
        (2.24, .038),
        (2.39, .033),
        (2.54, .028),
      ]) {
        final pan = m.random() * .44 - .22;
        m.air(at, .32, 5480, .72 * gain, pan: pan, decay: 2.4);
        m.air(at, .4, 3460, .23 * gain, damping: .018, pan: pan, decay: 1.6);
        m.air(at, .33, 4380, .46 * gain, damping: .1, pan: pan, decay: 2.2);
        for (final hz in [1180.0, 1612.0, 2100.0, 2626.0]) {
          final level = hz < 2000 && at < .6 ? .06 : .32 + .45 * m.random();
          m.tone(
            at + .034 * m.random(),
            .41,
            hz + m.random() * 22 - 11,
            gain * level,
            end: hz + m.random() * 20 - 10,
            vibrato: 9,
            rate: 17,
            pan: pan,
            decay: 2,
          );
        }
      }
    },
    room: .32,
    volume: .64,
  );
  cue(impacts, 'punch', 'Knockout', 360, (m) {
    m.air(0, .1, 500, 1.4, end: 1350, attack: .07, decay: 0);
    m.tone(.075, .27, 214, 1.5, end: 64, bend: 12, decay: 8);
    m.clap(.074, 1.8, .08);
    m.air(.08, .21, 570, 2.1, end: 180);
  });
  cue(impacts, 'bass', 'Bass drop', 1000, (m) {
    m.tone(
      0,
      .98,
      151,
      1,
      end: 31,
      bend: 3.1,
      wave: _Wave.chip,
      decay: .85,
      release: .24,
      attack: .012,
    );
    m.tone(0, .97, 302, .27, end: 62, bend: 3.1, decay: 2);
  }, room: .05);
  cue(impacts, 'crack', 'Quick snap', 440, (m) {
    for (final t in [0.0, .024, .08]) {
      m.air(t, .135, 3900, .86 - t * 7, decay: 13, attack: .0005);
      m.tone(t, .15, 640 + 4230 * t, .52, decay: 17);
    }
    m.air(.042, .34, 1760, .34, end: 410, decay: 7);
  });
  cue(impacts, 'cinematic', 'Trailer hit', 2200, (m) {
    m.air(0, .36, 130, 2, end: 2450, attack: .34, decay: 0);
    for (final hz in [55.0, 82.41, 110.0, 164.81]) {
      m.tone(
        .32,
        1.81,
        hz * 1.07,
        .39,
        end: hz,
        bend: 14,
        decay: 2.1,
        wave: _Wave.brass,
        release: .6,
      );
    }
    m.air(.32, 1.75, 630, 1.52, end: 140, damping: .18);
  }, room: .39);
  cue(impacts, 'glass', 'Crystal crash', 1450, (m) {
    m.air(0, .32, 4100, 1.2, damping: .45, decay: 7);
    for (var i = 0; i < 66; i++) {
      final t = m.random();
      m.tone(
        t * t * 1.14,
        .18 + .42 * m.random(),
        1350 + 2500 * m.random(),
        .36 * (1 - .8 * t),
        decay: 7,
        pan: 2 * m.random() - 1,
        wave: _Wave.bell,
      );
    }
  }, room: .18);

  const moves = 'Moves';
  cue(moves, 'whoosh', 'Fast whoosh', 620, (m) {
    m.air(
      0,
      .29,
      330,
      1.15,
      end: 2040,
      attack: .26,
      decay: 0,
      pan: -.9,
      travel: .9,
    );
    m.air(.255, .34, 2040, 1.13, end: 250, decay: 2.8, pan: 0, travel: .85);
    m.air(.11, .37, 180, 3.1, end: 80, decay: .2, attack: .16, release: .2);
  });
  cue(moves, 'swoop', 'Fly past', 900, (m) {
    m.air(
      0,
      .86,
      1080,
      1.8,
      end: 330,
      attack: .42,
      release: .43,
      decay: 0,
      pan: .9,
      travel: -1.8,
      damping: .19,
    );
    m.tone(0, .81, 660, .27, end: 125, attack: .32, decay: 0, release: .36);
  });
  cue(moves, 'zip', 'Zip', 330, (m) {
    m.tone(0, .23, 350, .52, end: 2080, attack: .055, decay: .42, release: .08);
    m.air(0, .29, 240, .86, end: 4200, pan: -.95, travel: 1.9, decay: 1);
  });
  cue(moves, 'riser', 'Build up', 1450, (m) {
    for (var i = 0; i < 4; i++) {
      m.tone(
        .014 * i,
        1.29,
        75 + 23.0 * i,
        .16,
        end: 530 + 181.0 * i,
        attack: 1.23,
        decay: 0,
        wave: _Wave.chip,
        pan: i * .4 - .6,
      );
    }
    m.air(0, 1.33, 410, 1.28, end: 4700, attack: 1.3, decay: 0);
    m.tone(1.31, .13, 120, 1.7, end: 56);
  });
  cue(moves, 'rewind', 'Tape rewind', 920, (m) {
    for (var i = 0; i < 10; i++) {
      final tone = 1320.0 - i * 79;
      m.tone(
        i * .084,
        .078,
        tone,
        .7,
        end: tone * .67,
        decay: .25,
        attack: .023,
        wave: _Wave.chip,
      );
    }
    m.air(0, .87, 3550, .35, end: 1100, decay: 1);
  });
  cue(moves, 'scratch', 'Record scratch', 680, (m) {
    for (final (at, d, a, b) in [
      (0.0, .21, 2600.0, 380.0),
      (.18, .13, 510.0, 1870.0),
      (.29, .35, 2150.0, 130.0),
    ]) {
      m.air(at, d, a, .65, end: b, damping: .15, decay: .85);
      m.tone(
        at,
        d,
        a / 3,
        .33,
        end: b / 3,
        wave: _Wave.brass,
        decay: 1.1,
        vibrato: 24,
        rate: 54,
      );
    }
  });
  cue(moves, 'glitch', 'Data glitch', 620, (m) {
    for (var i = 0; i < 21; i++) {
      final hz = 95.0 * (1 + (m.random() * 18).floor());
      final pan = i.isEven ? -.63 : .63;
      m.tone(
        i * .028,
        .023,
        hz,
        .68,
        wave: _Wave.chip,
        pan: pan,
        decay: .3,
        release: .003,
      );
      if (i % 4 == 0) m.air(i * .028, .042, 3400, .51, pan: -pan);
    }
  }, room: .025);

  const game = 'Game';
  cue(game, 'coin', 'Coin pickup', 440, (m) {
    m.tone(0, .095, 988, .66, wave: _Wave.chip, decay: .45);
    m.tone(.082, .33, 1319, .86, wave: _Wave.bell);
  });
  cue(game, 'levelup', 'Level up', 1020, (m) {
    const notes = [523.25, 659.25, 784.0, 1046.5, 1318.5, 1568.0];
    for (final (i, hz) in notes.indexed) {
      m.tone(i * .106, .35, hz, .51, wave: _Wave.chip, pan: i * .19 - .47);
    }
    m.tone(.53, .45, 523, .64, decay: 2.6);
  });
  cue(game, 'checkpoint', 'Checkpoint', 610, (m) {
    m.tone(0, .46, 740, .7, wave: _Wave.bell);
    m.tone(.122, .46, 1108.73, .58, wave: _Wave.bell);
    m.tone(.122, .46, 554.36, .38);
  });
  cue(game, 'powerup', 'Power boost', 880, (m) {
    for (var i = 0; i < 15; i++) {
      final hz = 185 * math.pow(2, (i + i % 3) / 5).toDouble();
      m.tone(
        i * .051,
        .086,
        hz,
        .51,
        end: hz * 1.14,
        decay: 1,
        wave: _Wave.chip,
      );
    }
  });
  cue(game, 'laser', 'Zap', 440, (m) {
    m.tone(0, .39, 2260, .79, end: 85, bend: 5, wave: _Wave.chip, decay: 1.7);
    m.tone(.043, .37, 1220, .45, end: 72, bend: 5, pan: .6);
  });
  cue(game, 'bonus', 'Bonus round', 750, (m) {
    for (final (i, hz) in [784.0, 1174.66, 988.0, 1568.0].indexed) {
      m.tone(
        i * .136,
        .28,
        hz,
        .62,
        wave: _Wave.bell,
        pan: i.isEven ? .44 : -.44,
      );
      m.tone(i * .136, .17, hz / 4, .41, decay: 2);
    }
  });
  cue(game, 'gameover', 'Game over', 1690, (m) {
    for (final (i, hz) in [392.0, 310.13, 261.63, 196.0].indexed) {
      final last = i == 3;
      m.tone(
        i * .262,
        last ? .84 : .26,
        hz,
        .63,
        end: last ? 78 : hz,
        vibrato: last ? 9 : 0,
        wave: _Wave.chip,
        decay: last ? 2 : .32,
      );
      m.tone(i * .262, .38, hz / 2, .67);
    }
  });

  const comedy = 'Comedy';
  cue(
    comedy,
    SoundSource.censorId,
    'Censor beep',
    1000,
    (m) {
      m.tone(0, 1, 1000, .05, decay: 0, attack: .004, release: .006);
    },
    room: .01,
    volume: .85,
  );
  cue(comedy, 'boing', 'Spring boing', 1000, (m) {
    m.tone(
      0,
      .95,
      580,
      .95,
      end: 227,
      bend: 6,
      vibrato: 81,
      rate: 12,
      decay: 2.6,
      wave: _Wave.chip,
    );
    m.tone(0, .92, 311, .52, end: 118, bend: 6, vibrato: 28, rate: 12);
  });
  cue(comedy, 'pop', 'Bubble pop', 240, (m) {
    m.tone(0, .18, 340, .93, end: 1420, bend: 2.5, attack: .008, decay: 5.8);
    m.air(.026, .08, 2500, .27);
  });
  cue(comedy, 'bonk', 'Hollow bonk', 410, (m) {
    for (final hz in [257.0, 437.0, 737.0]) {
      m.tone(0, .38, hz * 1.65, .68, end: hz, bend: 18, decay: 7);
    }
    m.clap(0, .6, -.1);
  });
  cue(comedy, 'fartreverb', 'Fart reverb', 3200, (m) {
    // Short groups of pulses with small variations in timing and pressure.
    for (final (start, period, count, gain) in const [
      (.001, .0054, 4, .68),
      (.026, .0055, 3, 1.0),
      (.043, .0064, 7, 1.0),
      (.089, .0048, 3, .9),
      (.106, .0046, 3, .84),
      (.121, .0041, 3, .89),
      (.133, .0045, 7, .94),
      (.165, .0045, 6, 1.0),
      (.194, .0039, 4, .7),
      (.211, .0042, 4, .65),
      (.228, .0033, 5, .54),
    ]) {
      for (var i = 0; i < count; i++) {
        final at = start + i * period + .00034 * m._noise();
        m.puff(at, period, gain * (1 + .16 * m._noise()), sharp: i.isEven);
      }
    }

    // As the pressure drops, a much raspier double pulse takes over.
    var at = .246;
    while (at < .477) {
      final level = .795 * math.exp(-15 * (at - .246));
      m.puff(at, .0032, level, sharp: true, rasp: 1.72);
      m.puff(at + .0032, .0034, level * .47, sharp: false, rasp: 1.72);
      at += (at < .327 ? .00935 : .008) + .00066 * m._noise();
    }

    m.air(0, .056, 645, 1.89, decay: 2.5);
    m.air(0, .208, 2220, .136, decay: 1.4);
    m.tone(.003, .084, 206, .29, end: 196, decay: 1.1);
    m.tone(.004, .06, 471, .24, end: 421, decay: 1.6);
    m.tone(.078, .068, 309, .31, end: 294, decay: 0, attack: .021);
    m.tone(.084, .066, 125, .27, end: 132, decay: 0, attack: .02);
    m.tone(.089, .05, 181, .4, end: 176, decay: 0, attack: .012);
    m.tone(.182, .066, 161, .3, end: 210, decay: 0, attack: .015);
    m.tone(
      .222,
      .31,
      218,
      .144,
      end: 221,
      attack: .059,
      decay: .4,
      release: .093,
    );
    m.hall();
  }, room: .04);
  cue(comedy, 'squeak', 'Rubber squeak', 530, (m) {
    m.tone(0, .16, 830, .47, end: 1680, decay: .3, wave: _Wave.chip);
    m.tone(.15, .34, 1730, .55, end: 800, decay: 1.8, vibrato: 67, rate: 24);
    m.air(0, .49, 1900, .26, damping: .21);
  });
  cue(comedy, 'whistle', 'Slide whistle', 1050, (m) {
    m.tone(0, .91, 1580, .68, end: 140, decay: .7, attack: .054, vibrato: 12);
    m.air(0, .93, 2320, .16, end: 530, decay: .4);
    m.tone(.875, .159, 153, .92, end: 60);
  });
  cue(comedy, 'trombone', 'Sad trombone', 2150, (m) {
    for (final (i, hz) in [293.66, 277.18, 261.63, 246.94].indexed) {
      final last = i == 3;
      m.tone(
        i * .39,
        last ? .91 : .38,
        hz,
        .56,
        end: last ? 170 : hz - 9,
        wave: _Wave.brass,
        attack: .046,
        release: .11,
        decay: .5,
        vibrato: last ? 10 : 2,
      );
    }
  });
  cue(
    comedy,
    'crickets',
    'Awkward silence',
    2250,
    (m) {
      for (var i = 0; i < 3; i++) {
        for (var j = 0; j < 5; j++) {
          final hz = 3310 + m.random() * 280;
          m.tone(
            .08 + i * .73 + j * .054,
            .038,
            hz,
            .38,
            end: hz + 120,
            pan: i.isOdd ? -.47 : .44,
            attack: .01,
            decay: .55,
          );
        }
      }
      m.air(0, 2.21, 1280, .021, decay: .1, attack: .1, release: .28);
    },
    room: .28,
    volume: .53,
  );

  const reactions = 'Reactions';
  cue(reactions, 'applause', 'Applause', 2300, (m) {
    for (var i = 0; i < 185; i++) {
      final t = m.random() * 2.14;
      final level = (.33 + m.random()) * math.min(1, (2.14 - t) * 1.9);
      m.clap(t, level, 2 * m.random() - 1);
    }
  }, room: .42);
  cue(reactions, 'cheer', 'Crowd goes wild', 2500, (m) {
    for (var i = 0; i < 16; i++) {
      final hz = 152 + m.random() * 220;
      m.voice(
        m.random() * .42,
        1.12 + m.random() * .89,
        hz,
        hz * .86,
        _Vowel.oo,
        _Vowel.ah,
        .27,
        arch: 54 + m.random() * 140,
        pan: m.random() * 2 - 1,
      );
    }
    m.air(0, 2.42, 1050, .89, end: 724, attack: .29, release: .87, decay: .66);
    m.tone(
      .46,
      .89,
      1390,
      .17,
      end: 2020,
      vibrato: 68,
      rate: 14,
      pan: -.62,
      decay: .55,
    );
    for (var i = 0; i < 46; i++) {
      m.clap(m.random() * 2.26, .29, m.random() * 2 - 1);
    }
  }, room: .44);
  cue(reactions, 'gasp', 'Sudden gasp', 820, (m) {
    m.air(
      0,
      .69,
      480,
      .92,
      end: 1260,
      attack: .075,
      release: .26,
      decay: 1.2,
      damping: .12,
    );
    m.air(.015, .65, 1800, .65, end: 2430, attack: .08, damping: .16);
    m.voice(.08, .51, 183, 373, _Vowel.ah, _Vowel.ee, .14, arch: 62);
  });
  cue(reactions, 'laugh', 'Cackle', 1320, (m) {
    for (final (i, hz) in [348.0, 265.0, 293.0, 246.0, 202.0].indexed) {
      final t = [0.0, .22, .376, .569, .87][i];
      m.air(t, .17, 820, .97, attack: .013, decay: 2.3, damping: .18);
      m.air(t, .13, 1340, .45, attack: .012, damping: .3);
      m.voice(
        t + .043,
        i == 4 ? .29 : .14,
        hz,
        hz * .61,
        _Vowel.ah,
        _Vowel.ah,
        .64 - i * .06,
        arch: 18,
        vibrato: 11,
      );
    }
  }, room: .21);
  cue(reactions, 'boo', 'Crowd boos', 1800, (m) {
    for (var i = 0; i < 12; i++) {
      final hz = 119 + 117 * m.random();
      m.voice(
        m.random() * .2,
        1.12 + .36 * m.random(),
        hz,
        hz * .61,
        _Vowel.oh,
        _Vowel.oo,
        .37,
        arch: 26,
        pan: m.random() * 2 - 1,
      );
    }
    m.air(0, 1.63, 867, .31, attack: .13, release: .53, decay: .72);
  }, room: .35);
  cue(reactions, 'drumroll', 'Drum roll', 1680, (m) {
    for (var i = 0; i < 32; i++) {
      final u = i / 32;
      final t = 1.34 * (1.36 * u - .36 * u * u) + .004 * m.random();
      final pan = i.isEven ? -.24 : .24;
      final velocity = (.17 + .7 * u) * (.72 + .43 * m.random());
      m.air(
        t,
        .13,
        2080 + m.random() * 970,
        velocity,
        pan: pan,
        damping: .93,
        decay: 3.3,
      );
      m.air(t, .04, 4300, velocity * .42, pan: pan);
      m.tone(
        t,
        .095,
        201 + m.random() * 30,
        velocity * .31,
        end: 164,
        pan: pan,
      );
    }
    m.tone(1.37, .29, 135, 1.1, end: 75, bend: 8);
    m.air(1.37, .3, 4900, .91);
  });

  const voices = 'Voices';
  cue(voices, 'wow', 'Wow!', 900, (m) {
    m.voice(
      0,
      .82,
      153,
      128,
      _Vowel.oo,
      _Vowel.ah,
      1,
      arch: 156,
      roundTrip: true,
    );
  });
  cue(voices, 'huh', 'Huh?', 520, (m) {
    m.air(0, .124, 1240, .36);
    m.voice(.04, .42, 138, 345, _Vowel.ah, _Vowel.ah, .65, arch: -53);
  });
  cue(voices, 'uhoh', 'Uh-oh', 920, (m) {
    m.voice(0, .26, 203, 234, _Vowel.ah, _Vowel.ah, .8, arch: 36);
    m.voice(.36, .49, 177, 111, _Vowel.oh, _Vowel.oo, 1);
  });
  cue(voices, 'nope', 'Nope', 620, (m) {
    m.voice(0, .12, 177, 200, _Vowel.nasal, _Vowel.nasal, .52);
    m.voice(.093, .322, 197, 116, _Vowel.oh, _Vowel.oo, .92, arch: 19);
    m.air(.451, .101, 1550, .7, end: 510, damping: .28);
  });
  cue(voices, 'yay', 'Yay!', 960, (m) {
    m.voice(
      0,
      .85,
      284,
      366,
      _Vowel.ee,
      _Vowel.ah,
      .95,
      arch: 135,
      roundTrip: true,
    );
    m.voice(
      .032,
      .85,
      215,
      285,
      _Vowel.ee,
      _Vowel.ah,
      .48,
      arch: 110,
      roundTrip: true,
      pan: -.5,
    );
  }, room: .23);
  cue(voices, 'robot', 'Robot chatter', 1200, (m) {
    for (final (i, hz) in [112.0, 168.0, 126.0, 84.0, 168.0].indexed) {
      final t = i * .215;
      m.voice(
        t,
        .205,
        hz,
        hz,
        _Vowel.values[i],
        _Vowel.values[4 - i],
        .86,
        vibrato: 0,
      );
      m.tone(
        t,
        .204,
        hz * 2,
        .26,
        wave: _Wave.chip,
        decay: .65,
        pan: i.isOdd ? .3 : -.3,
      );
    }
  }, room: .23);
  return sounds;
}
