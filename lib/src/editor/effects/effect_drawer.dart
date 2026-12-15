import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/punk_toggle.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../export/export_card.dart';
import '../../export/export_toggle.dart';
import '../text/caption.dart';
import '../text/caption_controller.dart';
import '../text/caption_drawer.dart';
import '../text/caption_timeline.dart';
import '../text/layer_slider.dart';
import '../timeline_position.dart';
import 'effect_kind.dart';
import 'effect_thumbnail.dart';

class EffectDrawer extends StatefulWidget {
  const EffectDrawer({
    super.key,
    required this.controller,
    required this.onClose,
    required this.onAdd,
    required this.onSelect,
    required this.onPreview,
    required this.onSeek,
  });

  final CaptionController controller;
  final VoidCallback onClose;
  final ValueChanged<EffectKind> onAdd;
  final ValueChanged<Caption> onSelect;
  final VoidCallback onPreview;
  final ValueChanged<Duration> onSeek;

  @override
  State<EffectDrawer> createState() => _EffectDrawerState();
}

class _EffectDrawerState extends State<EffectDrawer> {
  final _scroll = ScrollController();
  final _intensity = FocusNode();
  EffectGroup _group = EffectGroup.camera;
  int? _selection;
  CaptionController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_followSelection);
    _followSelection();
  }

  @override
  void didUpdateWidget(EffectDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != _controller) {
      oldWidget.controller.removeListener(_followSelection);
      _controller.addListener(_followSelection);
      _selection = null;
      _followSelection();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_followSelection);
    _scroll.dispose();
    _intensity.dispose();
    super.dispose();
  }

  void _add(EffectKind kind, {required bool fromKeyboard}) {
    final previous = _selection;
    widget.onAdd(kind);
    // Keep keyboard focus on the new edit when its tile scrolls out of view.
    if (!fromKeyboard || previous == _selection) return;
    final id = _selection;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && id == _selection && _intensity.context != null) {
        _intensity.requestFocus();
      }
    });
  }

  // Follow insertions and undo, without changing tabs during slider edits.
  void _followSelection() {
    final layer = _controller.selected;
    if (layer?.id == _selection) return;
    _selection = layer?.id;
    if (layer?.effect case final kind?) {
      _group = kind.group;
      if (_scroll.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final selected = _controller.selected;
        return LayerDrawerFrame(
          controller: _controller,
          scroll: _scroll,
          title: l10n.effectTitle,
          icon: PunkGlyph.effects,
          onClose: widget.onClose,
          children: [
            if (!_controller.ready)
              ExportCard(
                child: Text(
                  _controller.loading
                      ? l10n.captionLoading
                      : l10n.captionReadFailed,
                ),
              )
            else ...[
              if (_controller.layers.isNotEmpty)
                ExportCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      _picker(context, selected?.isEffect == true),
                      if (selected != null && selected.isEffect)
                        _EffectControls(
                          key: ValueKey(selected.id),
                          controller: _controller,
                          layer: selected,
                          intensityFocus: _intensity,
                          onPreview: widget.onPreview,
                          onSeek: widget.onSeek,
                        ),
                    ],
                  ),
                ),
              _browser(context),
            ],
          ],
        );
      },
    );
  }

  Widget _picker(BuildContext context, bool selected) {
    final l10n = context.l10n;
    final picker = LayerPicker(
      controller: _controller,
      onSelect: widget.onSelect,
      placeholder: _controller.layers.every((layer) => layer.isEffect)
          ? l10n.effectChoose
          : l10n.stickerSelect,
    );
    if (!selected) return picker;
    final actions = LayerActions(controller: _controller);
    return LayoutBuilder(
      builder: (context, box) =>
          box.maxWidth < 120 + MediaQuery.textScalerOf(context).scale(155)
          ? Column(
              spacing: 4,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                picker,
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: actions,
                ),
              ],
            )
          : Row(
              spacing: 8,
              children: [
                Expanded(child: picker),
                actions,
              ],
            ),
    );
  }

  Widget _browser(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return ExportCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.effectAdd,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact =
                  constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(295);
              return ExportToggle(
                label: l10n.effectGroups,
                options: [
                  for (final (group, label, icon) in [
                    (
                      EffectGroup.camera,
                      l10n.effectCamera,
                      PunkGlyph.videoCamera,
                    ),
                    (EffectGroup.glitch, l10n.effectGlitch, PunkGlyph.glitch),
                    (EffectGroup.light, l10n.effectLight, PunkGlyph.themeLight),
                    (EffectGroup.fun, l10n.effectFun, PunkGlyph.emoji),
                  ])
                    ExportToggleOption(
                      label: label,
                      icon: icon,
                      dense: true,
                      compact: compact,
                      tooltip: compact ? label : null,
                      selected: _group == group,
                      onTap: () => setState(() => _group = group),
                    ),
                ],
              );
            },
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final full =
                  constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(282);
              final width = full
                  ? constraints.maxWidth
                  : (constraints.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final kind in EffectKind.values)
                    if (kind.group == _group)
                      SizedBox(
                        key: ValueKey(kind),
                        width: width,
                        child: _EffectTile(
                          effect: kind,
                          onAdd: (keyboard) =>
                              _add(kind, fromKeyboard: keyboard),
                        ),
                      ),
                ],
              );
            },
          ),
          if (!MediaQuery.disableAnimationsOf(context))
            Text(
              l10n.effectHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.textColorSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

class _EffectControls extends StatelessWidget {
  const _EffectControls({
    super.key,
    required this.controller,
    required this.layer,
    required this.intensityFocus,
    required this.onPreview,
    required this.onSeek,
  });

  final CaptionController controller;
  final Caption layer;
  final FocusNode intensityFocus;
  final VoidCallback onPreview;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final effect = layer.effect!;
    return Column(
      spacing: 6,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CaptionTimes(controller: controller, layer: layer, onSeek: onSeek),
        _durationOptions(context),
        const Divider(height: 10),
        LayerSlider(
          controller: controller,
          focusNode: intensityFocus,
          label: l10n.effectIntensity,
          value: layer.intensity * 100,
          suffix: '%',
          onChanged: (v) =>
              controller.update(layer.copyWith(intensity: v / 100)),
        ),
        if (effect.hasFocus) ...[
          LayerSlider(
            controller: controller,
            label: l10n.effectFocusX,
            value: layer.x * 100,
            suffix: '%',
            onChanged: (v) => controller.update(layer.copyWith(x: v / 100)),
          ),
          LayerSlider(
            controller: controller,
            label: l10n.effectFocusY,
            value: layer.y * 100,
            suffix: '%',
            onChanged: (v) => controller.update(layer.copyWith(y: v / 100)),
          ),
        ],
        PunkSwitch(
          dense: true,
          label: l10n.effectBypass,
          value: layer.bypassed,
          onChanged: (v) => controller.update(layer.copyWith(bypassed: v)),
        ),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final compact =
                      box.maxWidth <
                      MediaQuery.textScalerOf(context).scale(145);
                  return CustomButton(
                    text: l10n.effectPreview,
                    prefixIcon: compact ? null : PunkGlyph.play,
                    style: CustomButtonStyle.primary,
                    padding: compact
                        ? const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 10,
                          )
                        : null,
                    onTap: onPreview,
                  );
                },
              ),
            ),
            RippleIcon(
              tooltip: l10n.effectReset,
              size: 18,
              padding: 10,
              background: Theme.of(context).inputBackground,
              borderRadius: BorderRadius.circular(5),
              iconWidget: const PunkIcon(PunkGlyph.reset, size: 18),
              onTap: () => controller.update(
                layer.copyWith(
                  intensity: effect.defaultIntensity,
                  bypassed: false,
                  x: .5,
                  y: .5,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _durationOptions(BuildContext context) {
    final theme = Theme.of(context);
    final frame = stepTimelineFrame(Duration.zero, controller.frameRate, 1);
    final scale = MediaQuery.textScalerOf(context);
    final label = Text(
      context.l10n.effectDuration,
      style: theme.textTheme.labelMedium,
    );
    Widget choice(int ms) {
      final duration = Duration(milliseconds: ms);
      final end = layer.start + duration;
      final selected = layer.end == end;
      final enabled = duration >= frame && end <= controller.duration;
      return Semantics(
        selected: selected,
        enabled: enabled,
        button: true,
        child: Material(
          clipBehavior: Clip.antiAlias,
          color: selected ? theme.accentSubtle : theme.buttonColorSecondary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(
              color: selected ? theme.accentColor : theme.border,
              width: selected ? 1 : .5,
            ),
          ),
          child: InkWell(
            onTap: !enabled
                ? null
                : () {
                    controller.update(layer.copyWith(end: end));
                    onSeek(layer.start + duration ~/ 2);
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                _seconds(duration),
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: !enabled
                      ? theme.textColorDisabled
                      : selected
                      ? theme.accentColor
                      : theme.textColorPrimary,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final options = [
      for (final ms in [250, 500, 1000, 2000]) choice(ms),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final inline = box.maxWidth >= scale.scale(275);
        final columns = box.maxWidth >= scale.scale(215) ? 4 : 2;
        return Column(
          spacing: 6,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!inline) label,
            for (int i = 0; i < options.length; i += columns)
              Row(
                spacing: 6,
                children: [
                  if (inline) SizedBox(width: scale.scale(68), child: label),
                  for (final option in options.skip(i).take(columns))
                    Expanded(child: option),
                ],
              ),
          ],
        );
      },
    );
  }
}

String _seconds(Duration duration) {
  final ms = duration.inMilliseconds;
  final digits = ms % 1000 == 0
      ? 0
      : ms % 100 == 0
      ? 1
      : 2;
  return '${(ms / 1000).toStringAsFixed(digits)} s';
}

class _EffectTile extends StatefulWidget {
  const _EffectTile({required this.effect, required this.onAdd});

  final EffectKind effect;
  final ValueChanged<bool> onAdd;

  @override
  State<_EffectTile> createState() => _EffectTileState();
}

class _EffectTileState extends State<_EffectTile> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effect = widget.effect;
    final active = _hover || _focus;
    return Semantics(
      button: true,
      label:
          '${context.l10n.effectAdd} · ${effect.label} · ${_seconds(effect.duration)}',
      child: Material(
        color: active ? theme.accentSubtle : theme.inputBackground,
        clipBehavior: Clip.antiAlias,
        shape: BeveledRectangleBorder(
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(8),
            bottomLeft: Radius.circular(8),
          ),
          side: BorderSide(
            color: active ? theme.accentColor : theme.border,
            width: active ? 1.5 : .5,
          ),
        ),
        child: InkWell(
          onHover: (hover) => setState(() => _hover = hover),
          onFocusChange: (focus) => setState(() => _focus = focus),
          onTap: () => widget.onAdd(_focus && !_hover),
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      EffectThumbnail(
                        effect: effect,
                        active:
                            active && !MediaQuery.disableAnimationsOf(context),
                      ),
                      if (active)
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Material(
                            color: theme.buttonColorPrimary,
                            borderRadius: BorderRadius.circular(5),
                            child: Padding(
                              padding: const EdgeInsets.all(3),
                              child: PunkIcon(
                                PunkGlyph.add,
                                size: 16,
                                color: theme.buttonTextColorPrimary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 7,
                  ),
                  child: Row(
                    spacing: 4,
                    children: [
                      Expanded(
                        child: Text(
                          effect.label,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                            color: theme.textColorPrimary,
                          ),
                        ),
                      ),
                      Text(
                        _seconds(effect.duration),
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.textColorSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
