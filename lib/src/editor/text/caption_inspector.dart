import 'dart:math' as math;

import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/menu.dart';
import '../../app/ui/punk_toggle.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../export/export_card.dart';
import '../../export/export_toggle.dart';
import 'caption.dart';
import 'caption_art.dart';
import 'caption_colors.dart';
import 'caption_controller.dart';
import 'layer_slider.dart';

enum _Panel { style, position, motion }

class CaptionInspector extends StatefulWidget {
  const CaptionInspector({
    super.key,
    required this.controller,
    required this.layer,
    required this.onPreview,
    this.animated = false,
  });

  final CaptionController controller;
  final Caption layer;
  final VoidCallback onPreview;
  final bool animated;

  @override
  State<CaptionInspector> createState() => _CaptionInspectorState();
}

class _CaptionInspectorState extends State<CaptionInspector> {
  late _Panel _panel = _layer.isSticker ? _Panel.position : _Panel.style;
  Caption get _layer => widget.layer;
  CaptionController get _controller => widget.controller;

  @override
  void didUpdateWidget(CaptionInspector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layer.isSticker != _layer.isSticker) {
      _panel = _layer.isSticker ? _Panel.position : _Panel.style;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ExportCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          // Hiding keeps the layer and its settings for a quick comparison.
          PunkSwitch(
            label: l10n.layerHide,
            padding: EdgeInsets.zero,
            value: _layer.bypassed,
            onChanged: (value) =>
                _controller.update(_layer.copyWith(bypassed: value)),
          ),
          if (widget.animated)
            PunkSwitch(
              label: l10n.stickerAnimate,
              padding: EdgeInsets.zero,
              value: _layer.animateSticker,
              onChanged: (value) =>
                  _controller.update(_layer.copyWith(animateSticker: value)),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final stacked =
                  constraints.maxWidth <
                  MediaQuery.textScalerOf(context)
                      .scale(_layer.isSticker ? 170 : 246);
              return ExportToggle(
                label: _layer.isSticker
                    ? l10n.stickerControls
                    : l10n.captionControls,
                axis: stacked ? Axis.vertical : Axis.horizontal,
                options: [
                  for (final (panel, label, icon) in [
                    if (!_layer.isSticker)
                      (_Panel.style, l10n.captionStyle, PunkGlyph.text),
                    (
                      _Panel.position,
                      l10n.captionPosition,
                      PunkGlyph.crosshair,
                    ),
                    (_Panel.motion, l10n.captionMotion, PunkGlyph.lightning),
                  ])
                    ExportToggleOption(
                      label: label,
                      icon: icon,
                      dense: !stacked,
                      selected: _panel == panel,
                      onTap: () => setState(() => _panel = panel),
                    ),
                ],
              );
            },
          ),
          switch (_panel) {
            _Panel.style => _style(context),
            _Panel.position => _position(context),
            _Panel.motion => _motion(context),
          },
        ],
      ),
    );
  }

  Widget _style(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        _presets(context),
        _typography(context),
        _slider(
          l10n.captionSize,
          value: _layer.fontSize,
          min: 14,
          max: 240,
          onChanged: (v) => _layer.copyWith(fontSize: v),
        ),
        const Divider(height: 4),
        CaptionColors(
          layer: _layer,
          onChanged: _controller.update,
          slider: _slider,
        ),
        PunkSwitch(
          dense: true,
          label: l10n.captionShadow,
          value: _layer.shadow,
          onChanged: (v) => _controller.update(_layer.copyWith(shadow: v)),
        ),
      ],
    );
  }

  Widget _presets(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    const sample = Caption(
      id: 0,
      text: 'Aa',
      start: Duration.zero,
      end: Duration(seconds: 1),
      width: .32,
      fontSize: 120,
    );
    return Semantics(
      container: true,
      label: l10n.captionPresets,
      child: Row(
        spacing: 5,
        children: [
          for (final (preset, label) in [
            (CaptionPreset.studio, l10n.captionStudio),
            (CaptionPreset.meme, l10n.captionMeme),
            (CaptionPreset.clean, l10n.captionClean),
            (CaptionPreset.neon, l10n.captionNeon),
            (CaptionPreset.comic, l10n.captionComic),
          ])
            Expanded(
              child: Semantics(
                button: true,
                selected: _layer.preset == preset,
                inMutuallyExclusiveGroup: true,
                child: Material(
                  color: Themes.dark.surfaceTertiary,
                  clipBehavior: Clip.antiAlias,
                  shape: BeveledRectangleBorder(
                    borderRadius: const BorderRadius.only(
                      topRight: Radius.circular(7),
                      bottomLeft: Radius.circular(7),
                    ),
                    side: _layer.preset == preset
                        ? BorderSide(width: 2, color: theme.accentColor)
                        : BorderSide.none,
                  ),
                  child: InkWell(
                    hoverColor: Colors.white.withValues(alpha: .1),
                    focusColor: theme.accentColor.withValues(alpha: .3),
                    onTap: () => _controller.update(_layer.applyPreset(preset)),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Column(
                        children: [
                          CaptionPreview(caption: sample.applyPreset(preset)),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              style: TextStyle(
                                color: _layer.preset == preset
                                    ? Themes.dark.colorScheme.secondary
                                    : Themes.dark.textColorPrimary,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _toggle(
    PunkGlyph icon,
    String label,
    bool active,
    Caption next, {
    bool exclusive = false,
  }) {
    final theme = Theme.of(context);
    return Semantics(
      toggled: exclusive ? null : active,
      selected: exclusive ? active : null,
      inMutuallyExclusiveGroup: exclusive,
      child: RippleIcon(
        tooltip: label,
        size: 18,
        padding: 6,
        background: active ? theme.accentSubtle : theme.inputBackground,
        borderRadius: BorderRadius.circular(4),
        iconWidget: PunkIcon(
          icon,
          size: 18,
          color: active ? theme.accentColor : theme.textColorSecondary,
        ),
        onTap: () => _controller.update(next),
      ),
    );
  }

  Widget _typography(BuildContext context) {
    final l10n = context.l10n;
    final font = PunkMenu<CaptionFont>.choice(
      value: _layer.font,
      tooltip: l10n.captionFont,
      items: [
        for (final value in CaptionFont.values)
          PunkMenuItem(
            value: value,
            label: value == CaptionFont.studio ? 'Chakra Petch' : value.family,
          ),
      ],
      onSelected: (v) => _controller.update(_layer.copyWith(font: v)),
    );
    final buttons = Row(
      spacing: 2,
      mainAxisSize: MainAxisSize.min,
      children: [
        _toggle(
          PunkGlyph.bold,
          l10n.captionBold,
          _layer.bold,
          _layer.copyWith(bold: !_layer.bold),
        ),
        _toggle(
          PunkGlyph.italic,
          l10n.captionItalic,
          _layer.italic,
          _layer.copyWith(italic: !_layer.italic),
        ),
        const Gap(4),
        for (final (align, label, icon) in [
          (TextAlign.left, l10n.captionAlignLeft, PunkGlyph.alignLeft),
          (TextAlign.center, l10n.captionAlignCenter, PunkGlyph.alignCenter),
          (TextAlign.right, l10n.captionAlignRight, PunkGlyph.alignRight),
        ])
          _toggle(
            icon,
            label,
            _layer.alignment == align,
            _layer.copyWith(alignment: align),
            exclusive: true,
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxWidth <
              200 + MediaQuery.textScalerOf(context).scale(114)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [font, buttons],
            )
          : Row(
              spacing: 6,
              children: [
                Expanded(child: font),
                buttons,
              ],
            ),
    );
  }

  Widget _position(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(
          _layer.isSticker
              ? l10n.stickerPositionHint
              : l10n.captionPositionHint,
          style: TextStyle(color: Theme.of(context).textColorSecondary),
        ),
        _slider(
          l10n.captionHorizontal,
          value: _layer.x * 100,
          suffix: '%',
          onChanged: (v) => _layer.copyWith(x: v / 100),
        ),
        _slider(
          l10n.captionVertical,
          value: _layer.y * 100,
          suffix: '%',
          onChanged: (v) => _layer.copyWith(y: v / 100),
        ),
        _slider(
          _layer.isSticker ? l10n.captionSize : l10n.captionWidth,
          min: _layer.isSticker ? 5 : 10,
          value: _layer.width * 100,
          suffix: '%',
          onChanged: (v) => _layer.copyWith(width: v / 100),
        ),
        _slider(
          l10n.captionAngle,
          min: -180,
          max: 180,
          value: _layer.angle.abs() <= math.pi
              ? _layer.angle * 180 / math.pi
              : (_layer.angle * 180 / math.pi + 180) % 360 - 180,
          suffix: '°',
          onChanged: (v) => _layer.copyWith(angle: v * math.pi / 180),
        ),
        _slider(
          l10n.captionOpacity,
          value: _layer.opacity * 100,
          suffix: '%',
          onChanged: (v) => _layer.copyWith(opacity: v / 100),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            CustomButton(
              style: CustomButtonStyle.secondary,
              prefixIcon: PunkGlyph.reset,
              text: l10n.captionResetPosition,
              onTap: () => _controller.update(
                _layer.copyWith(
                  x: .5,
                  y: .5,
                  width: _layer.isSticker ? Caption.stickerWidth : .8,
                  angle: 0,
                  flipX: false,
                  flipY: false,
                ),
              ),
            ),
            if (_layer.isSticker)
              Row(
                spacing: 6,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _toggle(
                    PunkGlyph.flipX,
                    l10n.stickerFlipX,
                    _layer.flipX,
                    _layer.copyWith(flipX: !_layer.flipX),
                  ),
                  _toggle(
                    PunkGlyph.flipY,
                    l10n.stickerFlipY,
                    _layer.flipY,
                    _layer.copyWith(flipY: !_layer.flipY),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget _motion(BuildContext context) {
    final l10n = context.l10n;
    final interval = _controller.timelineSpan(_layer);
    final enabled =
        _layer.entrance != CaptionMotion.none ||
        _layer.exit != CaptionMotion.none;
    final canPreview =
        (widget.animated && _layer.animateSticker) ||
        (enabled && interval.motionMicroseconds > 0);
    final max = ((interval.end - interval.start).inMilliseconds ~/ 2).clamp(
      1,
      5000,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final (label, motion, entrance) in [
          (l10n.captionEntrance, _layer.entrance, true),
          (l10n.captionExit, _layer.exit, false),
        ])
          MergeSemantics(
            child: Row(
              spacing: 8,
              children: [
                SizedBox(width: 54, child: Text(label)),
                Expanded(
                  child: PunkMenu<CaptionMotion>.choice(
                    value: motion,
                    items: [
                      PunkMenuItem(
                        value: CaptionMotion.none,
                        label: l10n.captionNone,
                      ),
                      PunkMenuItem(
                        value: CaptionMotion.fade,
                        label: l10n.captionFade,
                      ),
                      PunkMenuItem(
                        value: CaptionMotion.slide,
                        label: l10n.captionSlide,
                      ),
                      PunkMenuItem(
                        value: CaptionMotion.pop,
                        label: l10n.captionPop,
                      ),
                      PunkMenuItem(
                        value: CaptionMotion.bounce,
                        label: l10n.captionBounce,
                      ),
                      PunkMenuItem(
                        value: CaptionMotion.shake,
                        label: l10n.captionShake,
                      ),
                      PunkMenuItem(
                        value: CaptionMotion.spin,
                        label: l10n.captionSpin,
                      ),
                    ],
                    onSelected: (v) => _controller.update(
                      entrance
                          ? _layer.copyWith(entrance: v)
                          : _layer.copyWith(exit: v),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (enabled)
          _slider(
            l10n.captionMotionDuration,
            max: max.toDouble(),
            value: interval.motionMicroseconds / 1000,
            suffix: ' ms',
            onChanged: (v) => _layer.copyWith(
              motionDuration: Duration(milliseconds: v.round()),
            ),
          ),
        CustomButton(
          style: CustomButtonStyle.primary,
          text: l10n.captionPreview,
          prefixIcon: PunkGlyph.play,
          onTap: canPreview ? widget.onPreview : null,
        ),
      ],
    );
  }

  Widget _slider(
    String label, {
    required double value,
    required Caption Function(double) onChanged,
    double min = 0,
    double max = 100,
    String suffix = '',
  }) => LayerSlider(
    controller: _controller,
    label: label,
    value: value,
    min: min,
    max: max,
    suffix: suffix,
    onChanged: (v) => _controller.update(onChanged(v)),
  );
}
