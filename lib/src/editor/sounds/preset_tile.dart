import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../fun/fun_preset.dart';
import '../stickers/sticker_pack.dart';
import '../stickers/sticker_source.dart';
import '../text/caption_art.dart';
import '../text/caption_drawer.dart';

class PresetTile extends StatelessWidget {
  const PresetTile({
    super.key,
    required this.preset,
    required this.onTap,
    required this.onDelete,
  });
  final FunPreset preset;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    String seconds(Duration value) =>
        '${(value.inMicroseconds / 1000000).toStringAsFixed(2)} s';
    final length = seconds(preset.duration);
    final edited = seconds(preset.outputDuration);
    final timing = preset.hasTime
        ? '${l10n.funSourceLength} $length · ${l10n.funOutputLength} $edited'
        : length;
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.textColorSecondary,
    );
    final glyphs = preset.layers.map(layerGlyph).toSet();
    final contents = glyphs
        .map(
          (glyph) => switch (glyph) {
            PunkGlyph.speedTime => l10n.timeTitle,
            PunkGlyph.soundFx => l10n.soundTitle,
            PunkGlyph.effects => l10n.effectTitle,
            PunkGlyph.sticker => l10n.stickerTitle,
            _ => l10n.captionTitle,
          },
        )
        .join(', ');
    final stickerId = preset.layers
        .where((l) => l.isSticker)
        .firstOrNull
        ?.stickerId;
    final sticker = stickerPack.where((s) => s.id == stickerId).firstOrNull;
    final text = preset.layers
        .where((l) => l.isText && l.hasContent)
        .firstOrNull;
    final tint = [
      theme.accentColor,
      theme.colorScheme.secondary,
      theme.positiveColor,
      theme.textColorSecondary,
    ][preset.id.codeUnits.fold<int>(0, (sum, value) => sum + value) % 4];
    return Material(
      clipBehavior: Clip.antiAlias,
      color: theme.inputBackground,
      shape: BeveledRectangleBorder(
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(9),
          bottomLeft: Radius.circular(9),
        ),
        side: BorderSide(color: tint.withValues(alpha: .5), width: .7),
      ),
      child: Stack(
        children: [
          Semantics(
            button: true,
            label: '${l10n.funAdd} · ${preset.name} · $timing · $contents',
            child: InkWell(
              hoverColor: tint.withValues(alpha: .14),
              focusColor: tint.withValues(alpha: .24),
              onTap: onTap,
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 62,
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _Poster(tint, sticker),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              10,
                              9,
                              preset.custom ? 34 : 10,
                              9,
                            ),
                            child: sticker != null
                                ? null
                                : text != null
                                ? CaptionPreview(caption: text)
                                : Center(
                                    child: PunkIcon(
                                      glyphs.first,
                                      size: 38,
                                      color: tint,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 5, 8, 7),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 4,
                        children: [
                          Text(
                            preset.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              Wrap(
                                spacing: 4,
                                children: [
                                  for (final icon in glyphs)
                                    PunkIcon(icon, size: 14, color: tint),
                                ],
                              ),
                              if (!preset.hasTime)
                                Text(length, style: timeStyle),
                            ],
                          ),
                          if (preset.hasTime)
                            Wrap(
                              spacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(length, style: timeStyle),
                                PunkIcon(
                                  PunkGlyph.chevronRight,
                                  size: 12,
                                  color: tint,
                                ),
                                Text(edited, style: theme.textTheme.labelSmall),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (preset.custom)
            Positioned(
              top: 5,
              right: 5,
              child: RippleIcon(
                tooltip: l10n.funDelete,
                size: 15,
                padding: 6,
                background: theme.surfaceSecondary,
                borderRadius: BorderRadius.circular(4),
                iconWidget: const PunkIcon(PunkGlyph.delete, size: 15),
                onTap: onDelete,
              ),
            ),
        ],
      ),
    );
  }
}

class _Poster extends CustomPainter {
  const _Poster(this.tint, this.sticker);
  final Color tint;
  final StickerSource? sticker;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final paint = Paint()..color = tint.withValues(alpha: .08);
    canvas.drawRect(Offset.zero & size, paint);
    paint.color = tint.withValues(alpha: .18);
    final center = size.center(Offset.zero);
    for (int i = 0; i < 18; i++) {
      final angle = i * math.pi / 9;
      canvas.drawPath(
        Path()..addPolygon([
          center + Offset.fromDirection(angle, 10),
          center + Offset.fromDirection(angle - .05, size.width),
          center + Offset.fromDirection(angle + .05, size.width),
        ], true),
        paint,
      );
    }
    final art = sticker;
    if (art != null) {
      final width = math.min(
        size.width - 16,
        (size.height - 6) * art.aspectRatio,
      );
      final height = width / art.aspectRatio;
      canvas.translate((size.width - width) / 2, (size.height - height) / 2);
      art.paint(canvas, Size(width, height), Duration.zero);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Poster old) => tint != old.tint || sticker != old.sticker;
}
