import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

import '../app/ui/themes.dart';
import 'preview_playback_controls.dart';
import 'timeline_header.dart';

/// Playback and trimming share a row when the edit action is in the title bar.
/// Keep the filmstrip and time fields mounted when opening the export drawer
/// changes the number of rows above them.
class ClipPlaybackPanel extends StatelessWidget {
  const ClipPlaybackPanel({
    super.key,
    required this.header,
    required this.timeline,
    this.buildTransport,
  });

  final TimelineHeader header;
  final Widget timeline;
  final Widget Function(Widget? tools)? buildTransport;

  @override
  Widget build(BuildContext context) {
    return PunkSurface(
      depth: PunkDepth.panel,
      radius: 20,
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final transport = buildTransport;
          final combined =
              transport != null &&
              !header.showEdit &&
              header.position == null &&
              PreviewTransport.fitsTools(
                constraints.maxWidth,
                MediaQuery.textScalerOf(context),
                toolsWidth: TimelineTools.minimumWidth,
              );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (transport != null)
                transport(combined ? header.tools() : null),
              if (!combined) ...[if (transport != null) const Gap(8), header],
              const Gap(10),
              timeline,
            ],
          );
        },
      ),
    );
  }
}
