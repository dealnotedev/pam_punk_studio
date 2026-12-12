import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/gallery/highlight_event.dart';

void main() {
  const recording = 'Hunt  Showdown 2026.12.04 - 16.41.11.01';

  for (final (locale, kill, death) in const [
    ('de-de', 'Jäger getötet', 'Spieler am Boden'),
    ('en-us', 'Hunter killed', 'Player downed'),
    ('es-es', 'Has matado a un cazador', 'Has muerto'),
    ('fr-fr', 'Chasseur tué', 'Mort'),
    ('pl-pl', 'Zabity Łowca', 'Poległy Gracz'),
    ('pt-pt', 'Caçador morto', 'Caçador perdido'),
    ('ru-ru', 'противник убит', 'вас убили'),
    ('tr-tr', 'Düşman İndirildi', 'Öldün'),
    ('zh-chs', '击杀', '死亡'),
  ]) {
    test('recognizes both NVIDIA Hunt events for $locale', () {
      expect(
        HighlightEvent.fromFilename('$recording.$kill.DVR.mp4'),
        HighlightEvent.kill,
      );
      expect(
        HighlightEvent.fromFilename('$recording.$death.DVR.mp4'),
        HighlightEvent.death,
      );
    });
  }

  test('accepts mixed case and the Hunt Showdown 1896 prefix', () {
    const prefix = 'HUNT Showdown 1896 2026.12.04 - 16.41.11.123';
    expect(
      HighlightEvent.fromFilename('$prefix.JÄGER GETÖTET.dvr.MP4'),
      HighlightEvent.kill,
    );
    expect(
      HighlightEvent.fromFilename('$prefix.ВАС УБИЛИ.Dvr.mp4'),
      HighlightEvent.death,
    );
  });

  test('requires a known event in the Hunt DVR event field', () {
    for (final name in [
      'Other Game 2026.12.04 - 16.41.11.01.Mort.DVR.mp4',
      '$recording.DVR.mp4',
      '$recording.Unknown event.DVR.mp4',
      '$recording.Hunter killed twice.DVR.mp4',
      '$recording.вас убили.mp4',
      '$recording.击杀.edited.DVR.mp4',
      '$recording.Player downed.DVR.mp4.bak',
    ]) {
      expect(HighlightEvent.fromFilename(name), isNull, reason: name);
    }
  });
}
