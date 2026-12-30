import 'dart:async';

import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:window_manager/window_manager.dart';

import '../../l10n/l10n.dart';
import 'ui/buttons.dart';
import 'ui/ripple_icon.dart';
import 'ui/studio_wordmark.dart';
import 'ui/themes.dart';
import 'ui/title_bar_hover.dart';

typedef EditorHeader = ({String filename, VoidCallback? onDone});

class DesktopFrame extends StatefulWidget {
  const DesktopFrame({
    super.key,
    required this.customFrame,
    required this.child,
    this.onOpenExports,
    this.themeMode = ThemeMode.system,
    this.onThemeModeChanged,
  });

  final bool customFrame;
  final Widget child;
  final VoidCallback? onOpenExports;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeModeChanged;

  static ValueChanged<EditorHeader?>? editorOf(BuildContext context) =>
      context.findAncestorStateOfType<_DesktopFrameState>()?._setEditor;

  @override
  State<DesktopFrame> createState() => _DesktopFrameState();
}

class _DesktopFrameState extends State<DesktopFrame> {
  EditorHeader? _editor;

  void _setEditor(EditorHeader? editor) {
    if (mounted && _editor != editor) setState(() => _editor = editor);
  }

  @override
  Widget build(BuildContext context) {
    // Keep title bar tooltips outside the workspace Navigator. Paint the header
    // after the workspace so route barriers leave its semantics accessible.
    return Overlay.wrap(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        verticalDirection: VerticalDirection.up,
        children: [
          Expanded(child: widget.child),
          DesktopHeader(
            editor: _editor,
            customFrame: widget.customFrame,
            onOpenExports: widget.onOpenExports,
            themeMode: widget.themeMode,
            onThemeModeChanged: widget.onThemeModeChanged,
          ),
        ],
      ),
    );
  }
}

class DesktopHeader extends StatefulWidget {
  const DesktopHeader({
    super.key,
    required this.customFrame,
    this.editor,
    this.onOpenExports,
    this.themeMode = ThemeMode.system,
    this.onThemeModeChanged,
  });

  final bool customFrame;
  final EditorHeader? editor;
  final VoidCallback? onOpenExports;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeModeChanged;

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
    final l10n = context.l10n;
    final iconRadius = BorderRadius.circular(10);
    final spacious =
        MediaQuery.sizeOf(context).width >= 1120 &&
        MediaQuery.sizeOf(context).height >= 720;
    final title = Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 16, 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TitleBarHover(
              duration: const Duration(milliseconds: 280),
              builder: (blink) => RepaintBoundary(
                child: PunkIcon(
                  PunkGlyph.pam,
                  size: spacious ? 36 : 30,
                  blink: blink,
                ),
              ),
            ),
            const Gap(9),
            StudioWordmark(title: l10n.appTitle),
          ],
        ),
      ),
    );
    final toolbar = Container(
      height: spacious ? 60 : 42,
      color: theme.surfacePrimary,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (spacious)
            const Positioned(
              bottom: 0,
              left: 16,
              right: 16,
              child: IgnorePointer(child: PunkDivider(height: 6)),
            ),
          if (widget.customFrame)
            const DragToMoveArea(child: SizedBox.expand()),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: title,
                ),
              ),
              if (widget.editor case final editor?) ...[
                if (MediaQuery.sizeOf(context).width >= 660)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * .34,
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(end: 16),
                      // Pass drags over the filename to the title bar below.
                      child: IgnorePointer(
                        child: Text(
                          editor.filename,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontStyle: FontStyle.italic,
                            color: theme.textColorSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                SizedBox(
                  width: MediaQuery.textScalerOf(context)
                      .scale(92)
                      .clamp(92, 156),
                  child: CustomButton(
                    text: l10n.editDone,
                    tooltip: l10n.editExit,
                    prefixIcon: PunkGlyph.check,
                    style: CustomButtonStyle.primary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    onTap: editor.onDone,
                  ),
                ),
                const Gap(8),
              ] else if (widget.onOpenExports case final onOpenExports?)
                _ExportFolderButton(
                  label: l10n.exportFolder,
                  tooltip: l10n.openExportFolderTooltip,
                  onTap: onOpenExports,
                ),
              if (widget.onThemeModeChanged case final changeTheme?)
                if (spacious &&
                    MediaQuery.textScalerOf(context).scale(13) <= 16)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _ThemeSelector(
                      mode: widget.themeMode,
                      onChanged: changeTheme,
                    ),
                  )
                else
                  _ThemeButton(mode: widget.themeMode, onChanged: changeTheme),
              if (widget.customFrame) ...[
                const Gap(16),
                RippleIcon(
                  size: 16,
                  iconWidget: PunkIcon(
                    PunkGlyph.minimize,
                    size: 16,
                    color: theme.textColorPrimary,
                  ),
                  tooltip: l10n.windowMinimize,
                  borderRadius: iconRadius,
                  onTap: windowManager.minimize,
                ),
                RippleIcon(
                  size: 16,
                  iconWidget: PunkIcon(
                    _maximized ? PunkGlyph.restore : PunkGlyph.maximize,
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
                  iconWidget: PunkIcon(
                    PunkGlyph.close,
                    size: 16,
                    color: theme.textColorPrimary,
                  ),
                  tooltip: l10n.windowClose,
                  borderRadius: iconRadius,
                  hoverColor: const Color(0xFFD4183D),
                  onTap: windowManager.close,
                ),
              ],
              const Gap(8),
            ],
          ),
        ],
      ),
    );
    // Keep changing clip actions out of the window's accessibility node.
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Material(type: MaterialType.transparency, child: toolbar),
    );
  }
}

/// A sliding key in a single recess. Narrow title bars use the cycle button.
class _ThemeSelector extends StatelessWidget {
  const _ThemeSelector({required this.mode, required this.onChanged});
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final choices = [
      (ThemeMode.system, PunkGlyph.themeSystem, l10n.themeSystemLabel),
      (ThemeMode.light, PunkGlyph.themeLight, l10n.themeLightLabel),
      (ThemeMode.dark, PunkGlyph.themeDark, l10n.themeDarkLabel),
    ];
    final index = choices.indexWhere((choice) => choice.$1 == mode);
    return PunkSurface(
      depth: PunkDepth.inset,
      radius: 22,
      padding: const EdgeInsets.all(5),
      color: theme.inputBackground,
      child: SizedBox(
        height: 30,
        width: MediaQuery.textScalerOf(context).scale(13) * 22,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedAlign(
              alignment: AlignmentDirectional(index - 1.0, 0),
              duration: PunkMotion.duration(context),
              curve: Curves.easeOutCubic,
              child: FractionallySizedBox(
                widthFactor: 1 / choices.length,
                heightFactor: 1,
                child: const PunkSurface(radius: 17, child: SizedBox.expand()),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (value, glyph, label) in choices)
                  Expanded(
                    child: Semantics(
                      selected: mode == value,
                      button: true,
                      inMutuallyExclusiveGroup: true,
                      child: PunkAction(
                        onTap: () => onChanged(value),
                        depth: PunkDepth.flat,
                        radius: 16,
                        color: Colors.transparent,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            PunkIcon(
                              glyph,
                              size: 16,
                              color: mode == value
                                  ? theme.accentColor
                                  : theme.textColorSecondary,
                            ),
                            const Gap(6),
                            Flexible(
                              child: Text(
                                label,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: mode == value
                                      ? theme.accentColor
                                      : theme.textColorSecondary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeButton extends StatelessWidget {
  const _ThemeButton({required this.mode, required this.onChanged});

  final ThemeMode mode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (glyph, tooltip, next) = switch (mode) {
      ThemeMode.system => (
        PunkGlyph.themeSystem,
        l10n.themeSystem,
        ThemeMode.light,
      ),
      ThemeMode.light => (
        PunkGlyph.themeLight,
        l10n.themeLight,
        ThemeMode.dark,
      ),
      ThemeMode.dark => (PunkGlyph.themeDark, l10n.themeDark, ThemeMode.system),
    };
    return RippleIcon(
      size: 16,
      iconWidget: PunkIcon(
        glyph,
        size: 16,
        color: Theme.of(context).accentColor,
      ),
      tooltip: tooltip,
      borderRadius: BorderRadius.circular(8),
      onTap: () => onChanged(next),
    );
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
    return Semantics(
      container: true,
      button: true,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: showLabel,
        child: PunkAction(
          onTap: onTap,
          depth: PunkDepth.flat,
          radius: 10,
          color: Colors.transparent,
          hoverColor: tint.withValues(alpha: .09),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: showLabel ? 9 : 8),
            child: SizedBox(
              height: 30,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PunkIcon(PunkGlyph.folderOpen, size: 16, color: tint),
                  if (showLabel) ...[
                    const Gap(7),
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
    );
  }
}
