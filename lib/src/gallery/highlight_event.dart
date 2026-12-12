enum HighlightEvent {
  kill,
  death;

  static final _nvidiaHuntFilename = RegExp(
    r'^hunt\s+showdown(?:\s+1896)?\s+.+\.([^.]+)\.dvr\.[^.]+$',
    caseSensitive: false,
  );

  // HUNTER_KILLED and PLAYER_DOWNED names from NVIDIA Overlay's
  // Highlights/hunt_showdown/config.json, independent of the UI locale.
  static const _huntEvents = {
    'jäger getötet': kill,
    'spieler am boden': death,
    'hunter killed': kill,
    'player downed': death,
    'has matado a un cazador': kill,
    'has muerto': death,
    'chasseur tué': kill,
    'mort': death,
    'zabity łowca': kill,
    'poległy gracz': death,
    'caçador morto': kill,
    'caçador perdido': death,
    'противник убит': kill,
    'вас убили': death,
    'düşman indirildi': kill,
    'öldün': death,
    '击杀': kill,
    '死亡': death,
  };

  static HighlightEvent? fromFilename(String name) {
    final label = _nvidiaHuntFilename.firstMatch(name)?.group(1);
    return _huntEvents[label?.toLowerCase()];
  }
}
