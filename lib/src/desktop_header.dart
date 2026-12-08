import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../l10n/app_localizations.dart';
import 'listener_ui/ripple_icon.dart';
import 'listener_ui/themes.dart';

class DesktopFrame extends StatelessWidget {
  const DesktopFrame({
    super.key,
    required this.customFrame,
    required this.child,
  });

  final bool customFrame;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Navigator barriers cover only the workspace. This overlay hosts title-bar tooltips.
    return Overlay.wrap(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DesktopHeader(customFrame: customFrame),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class DesktopHeader extends StatefulWidget {
  const DesktopHeader({super.key, required this.customFrame});

  final bool customFrame;

  @override
  State<DesktopHeader> createState() => _DesktopHeaderState();
}

class _DesktopHeaderState extends State<DesktopHeader> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    if (widget.customFrame) {
      windowManager.addListener(this);
      unawaited(_readWindowState());
    }
  }

  @override
  void dispose() {
    if (widget.customFrame) windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _readWindowState() async {
    final maximized = await windowManager.isMaximized();
    if (mounted) setState(() => _maximized = maximized);
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);

  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final iconRadius = BorderRadius.circular(8);
    final title = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          DecoratedBox(
            decoration: ShapeDecoration(
              color: theme.colorScheme.secondary.withValues(alpha: 0.13),
              shape: const BeveledRectangleBorder(
                borderRadius: BorderRadius.only(
                  topRight: Radius.circular(8),
                  bottomLeft: Radius.circular(8),
                ),
              ),
            ),
            child: SizedBox.square(
              dimension: 25,
              child: Icon(
                Icons.bolt_rounded,
                size: 20,
                color: theme.colorScheme.secondary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              l10n.appTitle.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.textColorPrimary,
                fontSize: 16,
                letterSpacing: 0.45,
                fontWeight: FontWeight.w800,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
      ),
    );
    final toolbar = Container(
      height: 42,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.centerStart,
          end: AlignmentDirectional.centerEnd,
          colors: [
            theme.dark ? const Color(0xFF292050) : theme.accentSubtle,
            theme.surfaceSecondary,
          ],
          stops: const [0, 0.34],
        ),
        border: Border(bottom: BorderSide(color: theme.border, width: 0.5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: theme.dark ? 0.16 : 0.04),
            offset: const Offset(0, 1),
            blurRadius: 8,
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Row(
            children: [
              Expanded(
                child: widget.customFrame
                    ? DragToMoveArea(child: title)
                    : title,
              ),
              if (widget.customFrame) ...[
                const SizedBox(width: 5),
                RippleIcon(
                  size: 16,
                  iconWidget: Icon(
                    Icons.remove,
                    size: 16,
                    color: theme.textColorPrimary,
                  ),
                  tooltip: l10n.windowMinimize,
                  borderRadius: iconRadius,
                  onTap: windowManager.minimize,
                ),
                RippleIcon(
                  size: 16,
                  iconWidget: Icon(
                    _maximized ? Icons.filter_none : Icons.open_in_full,
                    size: _maximized ? 15 : 16,
                    color: theme.textColorPrimary,
                  ),
                  tooltip: _maximized
                      ? l10n.windowRestore
                      : l10n.windowMaximize,
                  borderRadius: iconRadius,
                  onTap: _maximized
                      ? windowManager.unmaximize
                      : windowManager.maximize,
                ),
                RippleIcon(
                  size: 16,
                  iconWidget: Icon(
                    Icons.close,
                    size: 16,
                    color: theme.textColorPrimary,
                  ),
                  tooltip: l10n.windowClose,
                  borderRadius: iconRadius,
                  hoverColor: const Color(0xFFD4183D),
                  onTap: windowManager.close,
                ),
              ],
              const SizedBox(width: 8),
            ],
          ),
          PositionedDirectional(
            start: 0,
            bottom: 0,
            width: 210,
            height: 1,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.centerStart,
                    end: AlignmentDirectional.centerEnd,
                    colors: [
                      theme.accentColor,
                      theme.accentColor.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return Material(type: MaterialType.transparency, child: toolbar);
  }
}
