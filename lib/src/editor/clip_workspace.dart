import 'package:material_ui/material_ui.dart';

import '../app/ui/workspace_toolbar.dart';

class ClipWorkspace extends StatefulWidget {
  const ClipWorkspace({super.key, required this.gallery, this.editorBuilder});

  final Widget gallery;
  final Widget Function(bool split)? editorBuilder;

  @override
  State<ClipWorkspace> createState() => _ClipWorkspaceState();
}

class _ClipWorkspaceState extends State<ClipWorkspace> {
  static const _galleryPaneWidth = 300.0;
  static const _minimumEditorPaneWidth = 560.0;
  static const _splitWidth = _galleryPaneWidth + _minimumEditorPaneWidth;

  double? _lastVisibleGalleryWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final buildEditor = widget.editorBuilder;
        final split =
            buildEditor != null && constraints.maxWidth >= _splitWidth;
        final showGallery = buildEditor == null || split;
        // Keep the hidden gallery at its previous width to preserve its scroll layout.
        if (showGallery) {
          _lastVisibleGalleryWidth = split
              ? _galleryPaneWidth
              : constraints.maxWidth;
        }
        return WorkspaceToolbarGroup(
          enabled: split,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Visibility(
                visible: showGallery,
                maintainState: true,
                child: SizedBox(
                  width: _lastVisibleGalleryWidth ?? constraints.maxWidth,
                  child: widget.gallery,
                ),
              ),
              if (buildEditor != null)
                Expanded(child: RepaintBoundary(child: buildEditor(split))),
            ],
          ),
        );
      },
    );
  }
}
