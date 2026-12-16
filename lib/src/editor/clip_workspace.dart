import 'dart:math' as math;

import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

import '../app/ui/workspace_toolbar.dart';
import 'panel_focus.dart';

class ClipWorkspace extends StatefulWidget {
  const ClipWorkspace({
    super.key,
    required this.gallery,
    this.editorBuilder,
    this.editing = false,
    this.exportPanel,
    this.exportOpen = false,
  });

  final Widget gallery;
  final Widget Function(bool split)? editorBuilder;
  final bool editing;
  final Widget? exportPanel;
  final bool exportOpen;

  @override
  State<ClipWorkspace> createState() => _ClipWorkspaceState();
}

class _ClipWorkspaceState extends State<ClipWorkspace> {
  static const _galleryPaneWidth = 300.0;
  static const _minimumEditorPaneWidth = 560.0;
  static const _splitWidth = _galleryPaneWidth + _minimumEditorPaneWidth;
  static const _exportPaneWidth = 368.0;

  double? _lastVisibleGalleryWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final buildEditor = widget.editorBuilder;
        final sideBySide =
            buildEditor != null &&
            !widget.editing &&
            constraints.maxWidth >= _splitWidth;
        final showGallery = buildEditor == null || sideBySide;
        if (showGallery) {
          _lastVisibleGalleryWidth = sideBySide
              ? _galleryPaneWidth
              : constraints.maxWidth;
        }
        final width = constraints.maxWidth;
        final panelWidth = math.min(width, _exportPaneWidth);
        final overlay = width < _minimumEditorPaneWidth + panelWidth;
        final hideGallery =
            sideBySide && !overlay && width < _splitWidth + panelWidth;
        final open =
            !widget.editing && widget.exportOpen && widget.exportPanel != null;
        final split = sideBySide && !(open && hideGallery);
        return TweenAnimationBuilder<double>(
          tween: Tween(end: open ? 1 : 0),
          duration: widget.editing || MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
          curve: Curves.easeInOutCubic,
          child: widget.editing ? null : widget.exportPanel,
          builder: (context, progress, panel) {
            final fraction = panel == null ? 0.0 : progress;
            final blocked = open && overlay;
            // Keep the editor mounted through both transitions. In a medium
            // window, slide the gallery out at its original layout width.
            return WorkspaceToolbarGroup(
              enabled: sideBySide,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ExcludeFocus(
                    excluding: blocked,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Visibility(
                          visible:
                              showGallery && !(hideGallery && fraction == 1),
                          maintainState: true,
                          child: ClipRect(
                            child: Align(
                              widthFactor: hideGallery ? 1 - fraction : 1,
                              alignment: Alignment.centerRight,
                              child: SizedBox(
                                width: _lastVisibleGalleryWidth ?? width,
                                child: widget.gallery,
                              ),
                            ),
                          ),
                        ),
                        if (buildEditor != null)
                          Expanded(
                            child: RepaintBoundary(child: buildEditor(split)),
                          ),
                        if (!overlay) Gap(panelWidth * fraction),
                      ],
                    ),
                  ),
                  if (overlay && fraction > 0)
                    ModalBarrier(
                      color: Colors.black.withValues(alpha: .55 * fraction),
                      dismissible: false,
                    ),
                  if (panel != null && (open || fraction > 0))
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: -panelWidth * (1 - fraction),
                      width: panelWidth,
                      child: IgnorePointer(
                        ignoring: !open,
                        child: PanelFocus(open: open, child: panel),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
