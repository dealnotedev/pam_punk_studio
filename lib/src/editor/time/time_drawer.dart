import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../../l10n/l10n.dart';
import '../../app/ui/buttons.dart';
import '../../app/ui/punk_toggle.dart';
import '../../app/ui/ripple_icon.dart';
import '../../app/ui/themes.dart';
import '../../app/ui/timecode.dart';
import '../../app/ui/units.dart';
import '../../export/export_card.dart';
import '../text/caption.dart';
import '../text/caption_controller.dart';
import '../text/caption_drawer.dart';
import '../text/caption_timeline.dart';
import '../timeline_timecodes.dart';
import 'time_edit.dart';
import 'time_rate.dart';
import 'time_tile.dart';

/// Pause comes before Freeze & Skip: it keeps every frame of the action.
const _library = [
  TimeKind.slowMotion,
  TimeKind.speedUp,
  TimeKind.speedRamp,
  TimeKind.pause,
  TimeKind.freezeFrame,
  TimeKind.reverse,
  TimeKind.replay,
  TimeKind.boomerang,
  TimeKind.stutter,
];

class TimeDrawer extends StatefulWidget {
  const TimeDrawer({
    super.key,
    this.mode = LayerToolMode.combined,
    required this.controller,
    required this.onAdd,
    required this.onSelect,
    required this.onPreview,
    required this.onClose,
    required this.onSeek,
    required this.outputDuration,
  });

  final LayerToolMode mode;
  final CaptionController controller;
  final ValueChanged<TimeKind> onAdd;
  final ValueChanged<Caption> onSelect;
  final VoidCallback onPreview;
  final VoidCallback onClose;
  final ValueChanged<Duration> onSeek;
  final Duration outputDuration;

  @override
  State<TimeDrawer> createState() => _TimeDrawerState();
}

class _TimeDrawerState extends State<TimeDrawer> {
  final _scroll = ScrollController();
  final _controls = FocusNode(canRequestFocus: false, skipTraversal: true);
  int? _selection;
  CaptionController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _selection = _controller.selected?.id;
    _controller.addListener(_followSelection);
  }

  @override
  void didUpdateWidget(TimeDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != _controller) {
      oldWidget.controller.removeListener(_followSelection);
      _controller.addListener(_followSelection);
      _followSelection();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_followSelection);
    _controls.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _add(TimeKind kind, {required bool fromKeyboard}) {
    final previous = _selection;
    widget.onAdd(kind);
    // A rejected insertion leaves the tile in focus for another choice.
    if (!fromKeyboard || previous == _selection) return;
    final id = _selection;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && id == _selection) {
        _controls.traversalDescendants.firstOrNull?.requestFocus();
      }
    });
  }

  void _followSelection() {
    final layer = _controller.selected;
    if (layer?.id == _selection) return;
    _selection = layer?.id;
    if (layer?.isTime != true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final selected = _controller.selected;
        return LayerDrawerFrame(
          mode: widget.mode,
          controller: _controller,
          scroll: _scroll,
          title: l10n.timeTitle,
          icon: PunkGlyph.speedTime,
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
              if (widget.mode.showsSettings)
                ExportCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        children: [
                          Text(
                            l10n.timeOutput,
                            style: theme.textTheme.labelLarge,
                          ),
                          Text(
                            timecode(widget.outputDuration),
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.secondary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      if (widget.mode == LayerToolMode.combined &&
                          _controller.layers.isNotEmpty)
                        _picker(context, selected?.isTime == true),
                      if (selected != null && selected.isTime)
                        _TimeSettings(
                          key: ValueKey(selected.id),
                          controls: _controls,
                          controller: _controller,
                          layer: selected,
                          onSeek: widget.onSeek,
                          onPreview: widget.onPreview,
                        ),
                    ],
                  ),
                ),
              if (widget.mode.showsLibrary)
                ExportCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      if (widget.mode == LayerToolMode.combined)
                        Text(
                          l10n.timeAdd,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      LayerTileGrid(
                        equalHeights: true,
                        children: [
                          for (final kind in _library)
                            TimeTile(
                              key: ValueKey(kind),
                              kind: kind,
                              onAdd: _add,
                            ),
                        ],
                      ),
                      Text(
                        MediaQuery.disableAnimationsOf(context)
                            ? l10n.timeStaticHint
                            : l10n.timeHint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.textColorSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _picker(BuildContext context, bool editing) {
    final picker = LayerPicker(
      controller: _controller,
      onSelect: widget.onSelect,
      placeholder: _controller.layers.every((l) => l.isTime)
          ? context.l10n.timeTimingChoose
          : null,
    );
    if (!editing) return picker;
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
}

class _TimeSettings extends StatelessWidget {
  const _TimeSettings({
    super.key,
    required this.controls,
    required this.controller,
    required this.layer,
    required this.onPreview,
    required this.onSeek,
  });
  final FocusNode controls;
  final CaptionController controller;
  final Caption layer;
  final VoidCallback onPreview;
  final ValueChanged<Duration> onSeek;
  TimeEdit get _edit => layer.timing!;

  void _update(TimeEdit timing) {
    controller.update(layer.copyWith(timing: timing, text: timing.kind.label));
  }

  void _changeRate(double value) {
    // Crossing 1× keeps the same interval and audio settings.
    final kind = value == 1
        ? _edit.kind
        : value < 1
        ? TimeKind.slowMotion
        : TimeKind.speedUp;
    _update(_edit.copyWith(kind: kind, speed: value, endSpeed: value));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final input = layer.end - layer.start;
    final output = layer.bypassed ? input : _edit.outputDuration(input);
    final showMute =
        !_edit.kind.holdsFrame && controller.source?.hasAudio != false;
    final showPitch = showMute && _edit.kind.supportsPreservePitch;
    return Column(
      spacing: 8,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CaptionTimes(controller: controller, layer: layer, onSeek: onSeek),
        Text(
          _summary(context, input, output),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.accentColor,
            fontWeight: FontWeight.w700,
          ),
        ),
        const Divider(height: 4),
        Text(
          switch (_edit.kind) {
            TimeKind.speedRamp => l10n.timeCurveDragHint,
            TimeKind.slowMotion when _edit.speed >= 1 =>
              l10n.timeSlowNormalHint,
            _ => timeEditHint(context, _edit.kind),
          },
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.textColorSecondary,
          ),
        ),
        Focus(
          focusNode: controls,
          child: Column(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ..._controls(context),
              if (showPitch)
                PunkSwitch(
                  padding: const EdgeInsets.fromLTRB(2, 8, 2, 2),
                  label: l10n.timePreservePitch,
                  value: _edit.preservePitch,
                  onChanged: (value) =>
                      _update(_edit.copyWith(preservePitch: value)),
                ),
              if (showMute)
                PunkSwitch(
                  padding: EdgeInsets.fromLTRB(2, showPitch ? 2 : 8, 2, 2),
                  label: l10n.timeMute,
                  value: _edit.muteAudio,
                  onChanged: (value) =>
                      _update(_edit.copyWith(muteAudio: value)),
                ),
            ],
          ),
        ),
        PunkSwitch(
          padding: EdgeInsets.fromLTRB(2, showMute ? 2 : 8, 2, 8),
          label: l10n.timeBypass,
          value: layer.bypassed,
          onChanged: (value) =>
              controller.update(layer.copyWith(bypassed: value)),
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
                    text: l10n.timePreview,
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
              tooltip: l10n.timeReset,
              size: 18,
              padding: 10,
              background: theme.inputBackground,
              borderRadius: BorderRadius.circular(5),
              iconWidget: const PunkIcon(PunkGlyph.reset, size: 18),
              onTap: () => controller.update(
                layer.copyWith(
                  bypassed: false,
                  timing: TimeEdit.defaults(_edit.kind),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// One plain line instead of separate recording and video lengths.
  String _summary(BuildContext context, Duration input, Duration output) {
    final l10n = context.l10n;
    String seconds(Duration value) => formatSeconds(l10n, value);
    if (layer.bypassed) return l10n.timeOffSummary;
    return switch (_edit.kind) {
      TimeKind.pause => l10n.timePauseSummary(seconds(_edit.hold)),
      TimeKind.freezeFrame => l10n.timeFreezeSummary(
        seconds(input),
        seconds(_edit.hold),
      ),
      _ => l10n.timeSummary(seconds(input), seconds(output)),
    };
  }

  List<Widget> _controls(BuildContext context) {
    final l10n = context.l10n;
    final edit = _edit;
    switch (edit.kind) {
      case TimeKind.slowMotion || TimeKind.speedUp:
        return [
          TimeRate(
            controller: controller,
            label: l10n.timeSpeed,
            value: edit.speed,
            onChanged: _changeRate,
          ),
          if (edit.kind == TimeKind.slowMotion && edit.speed <= 1)
            TimeCurvePicker(timing: edit, onChanged: _update),
        ];
      case TimeKind.speedRamp:
        return [
          RampGraph(controller: controller, timing: edit, onChanged: _update),
          TimeRate(
            controller: controller,
            label: l10n.timeStartSpeed,
            value: edit.speed,
            onChanged: (speed) => _update(edit.copyWith(speed: speed)),
          ),
          TimeRate(
            controller: controller,
            label: l10n.timeEndSpeed,
            value: edit.endSpeed,
            onChanged: (speed) => _update(edit.copyWith(endSpeed: speed)),
          ),
        ];
      case TimeKind.freezeFrame || TimeKind.pause:
        const holds = [
          Duration(milliseconds: 250),
          Duration(milliseconds: 500),
          Duration(seconds: 1),
          Duration(seconds: 2),
        ];
        final label = edit.kind == TimeKind.pause
            ? l10n.timePauseLength
            : l10n.timeFreezeLength;
        return [
          TimecodeField(
            label: label,
            seconds: true,
            value: edit.hold,
            bounds: (min: TimeEdit.minHold, max: TimeEdit.maxHold),
            enabled: controller.ready,
            onChanged: (value) => _update(edit.copyWith(hold: value)),
          ),
          TimeChoices(
            label: label,
            choices: [for (final hold in holds) formatSeconds(l10n, hold)],
            selected: holds.indexOf(edit.hold),
            onSelected: (i) => _update(edit.copyWith(hold: holds[i])),
          ),
        ];
      case TimeKind.replay || TimeKind.stutter:
        return [
          Text(l10n.timeRepeat, style: Theme.of(context).textTheme.labelMedium),
          TimeChoices(
            label: l10n.timeRepeat,
            choices: [
              for (int i = TimeEdit.minRepeats; i <= TimeEdit.maxRepeats; i++)
                l10n.playCount(i),
            ],
            selected: edit.repeats - TimeEdit.minRepeats,
            onSelected: (i) =>
                _update(edit.copyWith(repeats: i + TimeEdit.minRepeats)),
          ),
        ];
      case TimeKind.reverse || TimeKind.boomerang:
        return const [];
    }
  }
}
