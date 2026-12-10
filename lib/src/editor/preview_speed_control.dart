import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';

class PreviewSpeedControl extends StatelessWidget {
  const PreviewSpeedControl({
    super.key,
    required this.rate,
    required this.onChanged,
    required this.background,
    required this.foreground,
  });

  static const _rates = [0.25, 0.5, 1.0, 1.5, 2.0];
  static const _minimumHeight = 24.0;
  static const _fontSize = 11.0;
  static const _lineHeight = 1.2;
  static const _verticalPadding = 2.0;

  static double heightFor(TextScaler scaler) => math.max(
    _minimumHeight,
    scaler.scale(_fontSize) * _lineHeight + 2 * _verticalPadding,
  );

  final double rate;
  final ValueChanged<double>? onChanged;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final format = NumberFormat('0.##', l10n.localeName);
    final onChanged = this.onChanged;
    final radius = BorderRadius.circular(6);

    return Semantics(
      container: true,
      label: l10n.previewPlaybackSpeed,
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        child: Material(
          color: background,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: ToggleButtons(
            constraints: const BoxConstraints(
              minWidth: 32,
              minHeight: _minimumHeight,
            ),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            borderRadius: radius,
            renderBorder: false,
            color: foreground.withValues(alpha: 0.82),
            selectedColor: foreground,
            disabledColor: foreground.withValues(alpha: 0.45),
            fillColor: foreground.withValues(alpha: 0.24),
            hoverColor: foreground.withValues(alpha: 0.14),
            focusColor: foreground.withValues(alpha: 0.18),
            textStyle: const TextStyle(
              fontSize: _fontSize,
              fontWeight: FontWeight.w700,
              height: _lineHeight,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            isSelected: [for (final option in _rates) option == rate],
            onPressed: onChanged == null
                ? null
                : (index) => onChanged(_rates[index]),
            children: [
              for (final option in _rates)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: _verticalPadding,
                  ),
                  child: Text(
                    l10n.previewPlaybackSpeedMultiplier(format.format(option)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
