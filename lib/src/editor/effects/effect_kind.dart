enum EffectGroup { camera, glitch, light, fun }

/// The enum names are stored in recording projects. Labels are for display.
enum EffectKind {
  punchZoom('Punch Zoom', EffectGroup.camera, 550, .7, hasFocus: true),
  smoothZoom('Smooth Zoom', EffectGroup.camera, 2400, .55, hasFocus: true),
  shake('Shake', EffectGroup.camera, 700, .5),
  impact('Impact', EffectGroup.camera, 450, .65, hasFocus: true),
  rgbSplit('RGB Split', EffectGroup.glitch, 800, .5),
  digitalGlitch('Digital Glitch', EffectGroup.glitch, 650, .55),
  vhs('VHS', EffectGroup.glitch, 3000, .6),
  pixelate('Pixelate', EffectGroup.glitch, 1500, .5),
  whiteFlash('White Flash', EffectGroup.light, 350, .65),
  blackFlash('Black Flash', EffectGroup.light, 350, .8),
  neonGlow('Neon Glow', EffectGroup.light, 2500, .65),
  blackAndWhite('Black & White', EffectGroup.light, 3000, 1),
  negative('Negative', EffectGroup.light, 900, 1),
  dramaticRed('Dramatic Red', EffectGroup.light, 1600, .75),
  fisheye('Fisheye', EffectGroup.fun, 1800, .65, hasFocus: true),
  spin('Spin', EffectGroup.fun, 1000, 1),
  screenFlip('Screen Flip', EffectGroup.fun, 1200, 1),
  comicBook('Comic Book', EffectGroup.fun, 2500, .85),
  earthquake('Earthquake', EffectGroup.fun, 1300, .55);

  const EffectKind(
    this.label,
    this.group,
    this._milliseconds,
    this.defaultIntensity, {
    this.hasFocus = false,
  });

  final String label;
  final EffectGroup group;
  final int _milliseconds;
  final double defaultIntensity;
  final bool hasFocus;

  Duration get duration => Duration(milliseconds: _milliseconds);
}
