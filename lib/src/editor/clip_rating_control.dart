import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../app/ui/clip_rating_star.dart';
import '../app/ui/themes.dart';

class ClipRatingControl extends StatefulWidget {
  const ClipRatingControl({
    super.key,
    required this.rating,
    required this.onRate,
    this.loading = false,
  });

  final int? rating;
  final ValueChanged<int>? onRate;
  final bool loading;

  @override
  State<ClipRatingControl> createState() => _ClipRatingControlState();
}

class _ClipRatingControlState extends State<ClipRatingControl> {
  int? _hoveredStars;

  bool get _enabled => widget.onRate != null && !widget.loading;

  @override
  void didUpdateWidget(covariant ClipRatingControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled || widget.rating != oldWidget.rating) _hoveredStars = null;
  }

  void _setHoveredStars(int? stars) {
    if (_hoveredStars == stars) return;
    setState(() => _hoveredStars = stars);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hovered = _enabled ? _hoveredStars : null;
    final filledStars = hovered ?? widget.rating ?? 0;
    final fillColor = !_enabled || filledStars == 0
        ? theme.textColorDisabled
        : clipRatingColor(theme, filledStars);
    return Semantics(
      label: widget.loading ? context.l10n.clipRatingLoading : null,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: MouseRegion(
          onExit: (_) => _setHoveredStars(null),
          child: Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var stars = 1; stars <= 10; stars++)
                  _buildStar(
                    context,
                    stars,
                    color: stars <= filledStars
                        ? fillColor
                        : _enabled
                        ? theme.textColorSecondary
                        : theme.textColorDisabled,
                    filled: stars <= filledStars,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStar(
    BuildContext context,
    int stars, {
    required Color color,
    required bool filled,
  }) {
    final l10n = context.l10n;
    final onRate = _enabled ? widget.onRate : null;
    final selected = widget.rating == stars;
    final action = selected ? l10n.clipRatingClear : l10n.clipRatingSet(stars);
    return Semantics(
      button: true,
      enabled: _enabled,
      selected: selected,
      label: action,
      child: MouseRegion(
        onEnter: _enabled ? (_) => _setHoveredStars(stars) : null,
        child: InkWell(
          onTap: onRate == null
              ? null
              : () {
                  _setHoveredStars(null);
                  onRate(stars);
                },
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 16,
            height: 32,
            child: Center(
              child: ClipRatingStar(color: color, filled: filled),
            ),
          ),
        ),
      ),
    );
  }
}
