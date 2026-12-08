import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../l10n/app_localizations.dart';
import 'listener_ui/ripple_icon.dart';
import 'listener_ui/themes.dart';

class DesktopHeader extends StatefulWidget {
  const DesktopHeader({
    super.key,
    required this.customFrame,
    required this.actions,
  });

  final bool customFrame;
  final List<Widget> actions;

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

  Widget _captionIcon(String name, Color color) => ImageIcon(
    AssetImage('assets/listener_ui/ic_${name}_white_16dp.png'),
    size: 16,
    color: color,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final iconRadius = BorderRadius.circular(8);
    final title = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Icon(Icons.content_cut, size: 19, color: theme.accentColor),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              l10n.appTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: theme.textColorPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
    return Container(
      height: 42,
      decoration: BoxDecoration(
        color: theme.surfaceSecondary,
        border: Border(bottom: BorderSide(color: theme.border, width: 0.5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: theme.dark ? 0.16 : 0.04),
            offset: const Offset(0, 1),
            blurRadius: 8,
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: widget.customFrame ? DragToMoveArea(child: title) : title,
          ),
          ...widget.actions,
          if (widget.customFrame) ...[
            const SizedBox(width: 5),
            RippleIcon(
              size: 16,
              iconWidget: _captionIcon('minimize', theme.textColorPrimary),
              tooltip: l10n.windowMinimize,
              borderRadius: iconRadius,
              onTap: windowManager.minimize,
            ),
            RippleIcon(
              size: 16,
              iconWidget: _maximized
                  ? Icon(
                      Icons.filter_none,
                      size: 15,
                      color: theme.textColorPrimary,
                    )
                  : _captionIcon('maximize', theme.textColorPrimary),
              tooltip: _maximized ? l10n.windowRestore : l10n.windowMaximize,
              borderRadius: iconRadius,
              onTap: _maximized
                  ? windowManager.unmaximize
                  : windowManager.maximize,
            ),
            RippleIcon(
              size: 16,
              iconWidget: _captionIcon('close', theme.textColorPrimary),
              tooltip: l10n.windowClose,
              borderRadius: iconRadius,
              hoverColor: const Color(0xFFD4183D),
              onTap: windowManager.close,
            ),
          ],
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}
