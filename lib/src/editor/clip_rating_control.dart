import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';

import '../../l10n/l10n.dart';
import '../app/ui/clip_rating_star.dart';
import '../app/ui/menu.dart';
import '../app/ui/themes.dart';

class ClipRatingControl extends StatefulWidget {
  const ClipRatingControl({
    super.key,
    required this.rating,
    required this.onRate,
    this.loading = false,
  });

  final int? rating;

  /// Choosing the saved score again clears the rating.
  final ValueChanged<int>? onRate;
  final bool loading;

  @override
  State<ClipRatingControl> createState() => _ClipRatingControlState();
}

class _ClipRatingControlState extends State<ClipRatingControl> {
  final _menu = MenuController();
  final _initialChoice = FocusNode();
  Timer? _hoverTimer;
  bool _pinned = false;

  bool get _enabled => widget.onRate != null && !widget.loading;

  @override
  void didUpdateWidget(ClipRatingControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled || widget.rating != oldWidget.rating) {
      _hoverTimer?.cancel();
      if (_menu.isOpen) _menu.close();
    }
  }

  @override
  void dispose() {
    _hoverTimer?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_escape);
    _initialChoice.dispose();
    super.dispose();
  }

  // Hover leaves the editor's keyboard focus where it is.
  KeyEventResult _escape(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        ModalRoute.isCurrentOf(context) == true) {
      _menu.close();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _activate() {
    _hoverTimer?.cancel();
    if (_pinned) {
      _menu.close();
      return;
    }
    _pinned = true;
    if (!_menu.isOpen) _menu.open();
    _initialChoice.requestFocus();
  }

  void _leave() {
    _hoverTimer?.cancel();
    if (!_pinned && _menu.isOpen) {
      _hoverTimer = Timer(const Duration(milliseconds: 240), _menu.close);
    }
  }

  void _select(int score) {
    if (!_enabled || !_menu.isOpen) return;
    _menu.close();
    widget.onRate!(score);
  }

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: PunkMenu.activationShortcuts,
    child: RawMenuAnchor(
      controller: _menu,
      onOpen: () => FocusManager.instance.addEarlyKeyEventHandler(_escape),
      onClose: () {
        _hoverTimer?.cancel();
        _pinned = false;
        FocusManager.instance.removeEarlyKeyEventHandler(_escape);
      },
      builder: (context, menu, _) => _trigger(context, menu.isOpen),
      overlayBuilder: _popup,
    ),
  );

  Widget _trigger(BuildContext context, bool open) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final rating = widget.rating;
    final color = !_enabled
        ? theme.textColorDisabled
        : rating == null
        ? theme.textColorSecondary
        : clipRatingColor(theme, rating);
    final content = Container(
      constraints: const BoxConstraints(minWidth: 68, minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ClipRatingStar(color: color, filled: rating != null, size: 18),
          if (rating != null) ...[
            const Gap(4),
            Text(
              '$rating',
              style: TextStyle(
                color: color,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const Gap(4),
          RotatedBox(
            quarterTurns: open ? 2 : 0,
            child: PunkIcon(
              PunkGlyph.chevronDown,
              size: 13,
              color: _enabled ? theme.textColorSecondary : color,
            ),
          ),
        ],
      ),
    );
    return MouseRegion(
      onEnter: (event) {
        _hoverTimer?.cancel();
        if (_enabled && !open && event.kind == PointerDeviceKind.mouse) {
          _hoverTimer = Timer(const Duration(milliseconds: 180), _menu.open);
        }
      },
      onExit: (_) => _leave(),
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowDown): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.arrowUp): ActivateIntent(),
        },
        child: Semantics(
          container: true,
          button: true,
          enabled: _enabled,
          expanded: open,
          label: widget.loading ? l10n.clipRatingLoading : l10n.clipRating,
          value: rating == null ? null : l10n.clipRatingValueLabel(rating),
          child: Material(
            color: Color.lerp(theme.surfaceSecondary, color, open ? .16 : .10),
            borderRadius: BorderRadius.circular(7),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _enabled ? _activate : null,
              hoverColor: color.withValues(alpha: .07),
              focusColor: theme.accentColor.withValues(alpha: .2),
              child: ExcludeSemantics(child: content),
            ),
          ),
        ),
      ),
    );
  }

  Widget _popup(BuildContext context, RawMenuOverlayInfo info) {
    final anchor = info.anchorRect;
    final size = info.overlaySize;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width = math.min(size.width - 16, 346.0 * math.max(1.0, scale));
    return Positioned(
      top: anchor.bottom,
      left: (anchor.right - width).clamp(8.0, size.width - width - 8),
      width: width,
      child: TapRegion(
        groupId: info.tapRegionGroupId,
        onTapOutside: (_) => _menu.close(),
        child: MouseRegion(
          onEnter: (_) => _hoverTimer?.cancel(),
          onExit: (_) => _leave(),
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: FocusScope(
              skipTraversal: true,
              onFocusChange: (focused) {
                if (!focused && _pinned && _menu.isOpen) _menu.close();
              },
              child: _RatingPanel(
                rating: widget.rating,
                initialChoice: _initialChoice,
                onSelect: _select,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RatingPanel extends StatefulWidget {
  const _RatingPanel({
    required this.rating,
    required this.initialChoice,
    required this.onSelect,
  });

  final int? rating;
  final FocusNode initialChoice;
  final ValueChanged<int> onSelect;

  @override
  State<_RatingPanel> createState() => _RatingPanelState();
}

class _RatingPanelState extends State<_RatingPanel> {
  int? _hovered;
  int? _focused;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 6,
      color: theme.surfaceSecondary,
      shadowColor: Colors.black.withValues(alpha: theme.dark ? .42 : .16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: theme.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _header(context),
            const Gap(5),
            Row(
              children: [
                for (int score = 1; score <= 10; score++) ...[
                  if (score > 1) const Gap(2),
                  Expanded(child: _choice(context, score)),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final preview = _hovered ?? _focused ?? widget.rating;
    final title = TextStyle(
      color: theme.textColorPrimary,
      fontSize: 13,
      fontWeight: FontWeight.w700,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 28),
      child: Row(
        children: [
          const Gap(3),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                children: [
                  Text(l10n.clipRatingTitle, style: title),
                  if (preview != null) ...[
                    const Gap(5),
                    Text(
                      '$preview/10',
                      style: title.copyWith(
                        color: clipRatingColor(theme, preview),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (widget.rating case final rating?)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: theme.textColorSecondary,
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                textStyle: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: () => widget.onSelect(rating),
              child: Text(l10n.clipRatingClear),
            ),
        ],
      ),
    );
  }

  Widget _choice(BuildContext context, int score) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final selected = widget.rating == score;
    final active = (_hovered ?? _focused) == score;
    final color = clipRatingColor(theme, score);
    final fill = selected
        ? color
        : active
        ? Color.lerp(theme.surfaceSecondary, color, .11)!
        : theme.surfacePrimary;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(6),
      side: active && !selected
          ? BorderSide(color: color, width: 1.5)
          : BorderSide.none,
    );
    return Semantics(
      button: true,
      selected: selected,
      label: selected
          ? l10n.clipRatingClearValue(score)
          : l10n.clipRatingSet(score),
      child: Ink(
        decoration: ShapeDecoration(color: fill, shape: shape),
        child: InkWell(
          customBorder: shape,
          focusNode: score == (widget.rating ?? 1)
              ? widget.initialChoice
              : null,
          onHover: (over) => setState(() => _hovered = over ? score : null),
          onFocusChange: (focused) =>
              setState(() => _focused = focused ? score : null),
          onTap: () => widget.onSelect(score),
          child: ExcludeSemantics(
            child: Container(
              constraints: const BoxConstraints(minHeight: 32),
              padding: const EdgeInsets.symmetric(vertical: 6),
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '$score',
                  style: TextStyle(
                    color: selected
                        ? theme.surfaceSecondary
                        : active
                        ? color
                        : theme.textColorPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
