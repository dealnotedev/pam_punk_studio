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
    this.onOpenExports,
  });

  final bool customFrame;
  final Widget child;
  final VoidCallback? onOpenExports;

  @override
  Widget build(BuildContext context) {
    // Keep title bar tooltips outside the workspace Navigator. Paint the header
    // after the workspace so route barriers leave its semantics accessible.
    return Overlay.wrap(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        verticalDirection: VerticalDirection.up,
        children: [
          Expanded(child: child),
          DesktopHeader(customFrame: customFrame, onOpenExports: onOpenExports),
        ],
      ),
    );
  }
}

class DesktopHeader extends StatefulWidget {
  const DesktopHeader({
    super.key,
    required this.customFrame,
    this.onOpenExports,
  });

  final bool customFrame;
  final VoidCallback? onOpenExports;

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
        mainAxisSize: MainAxisSize.min,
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
          Flexible(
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
          if (widget.customFrame)
            const DragToMoveArea(child: SizedBox.expand()),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(child: IgnorePointer(child: title)),
                    if (widget.onOpenExports case final onOpenExports?)
                      _ExportFolderButton(
                        label: l10n.exportedVideos,
                        tooltip: l10n.openExportFolderTooltip,
                        onTap: onOpenExports,
                      ),
                  ],
                ),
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

class _ExportFolderButton extends StatelessWidget {
  const _ExportFolderButton({
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showLabel =
        MediaQuery.sizeOf(context).width >= 520 &&
        MediaQuery.textScalerOf(context).scale(12) <= 17;
    final tint = theme.accentColor;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(7),
      side: BorderSide(color: tint.withValues(alpha: 0.36)),
    );
    return Semantics(
      container: true,
      button: true,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: showLabel,
        child: Material(
          color: tint.withValues(alpha: 0.10),
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: shape,
            hoverColor: tint.withValues(alpha: 0.16),
            focusColor: tint.withValues(alpha: 0.24),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: showLabel ? 9 : 8),
              child: SizedBox(
                height: 30,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.folder_open_outlined, size: 16, color: tint),
                    if (showLabel) ...[
                      const SizedBox(width: 7),
                      Text(
                        label,
                        style: TextStyle(
                          color: theme.textColorPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
