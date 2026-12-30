import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/menu.dart';
import '../app/ui/themes.dart';
import '../app/ui/units.dart';

class PreviewSpeedControl extends StatelessWidget {
  const PreviewSpeedControl({
    super.key,
    required this.rate,
    required this.onChanged,
    required this.background,
    required this.foreground,
    this.inline = false,
  });

  static const _rates = [0.25, 0.5, 1.0, 1.5, 2.0];
  static const _minimumHeight = 26.0;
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

  /// Use a single menu key beside the inline volume slider.
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final onChanged = this.onChanged;
    if (inline) {
      return PunkMenu<double>.choice(
        value: rate,
        title: l10n.previewPlaybackSpeed,
        tooltip: l10n.previewPlaybackSpeed,
        onSelected: onChanged,
        items: [
          for (final option in _rates)
            PunkMenuItem(value: option, label: formatRate(l10n, option)),
        ],
      );
    }
    // The overlay can appear over any image, including in the light theme.
    return Theme(
      data: Themes.dark,
      child: Semantics(
        container: true,
        label: l10n.previewPlaybackSpeed,
        child: Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final option in _rates)
                  Semantics(
                    button: true,
                    enabled: onChanged != null,
                    selected: option == rate,
                    inMutuallyExclusiveGroup: true,
                    child: PunkAction(
                      onTap: onChanged == null ? null : () => onChanged(option),
                      radius: 9,
                      depth: PunkDepth.flat,
                      selected: option == rate,
                      color: option == rate
                          ? foreground.withValues(alpha: .23)
                          : Colors.transparent,
                      hoverColor: foreground.withValues(
                        alpha: option == rate ? .28 : .12,
                      ),
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: _minimumHeight,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: _verticalPadding,
                        ),
                        child: Center(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: Text(
                            formatRate(l10n, option),
                            style: TextStyle(
                              color: foreground.withValues(
                                alpha: onChanged == null
                                    ? .45
                                    : option == rate
                                    ? 1
                                    : .82,
                              ),
                              fontSize: _fontSize,
                              fontWeight: FontWeight.w700,
                              height: _lineHeight,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ),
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
