import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/clip_playback_panel.dart';
import 'package:pam_punk_studio/src/editor/crop_controls.dart';
import 'package:pam_punk_studio/src/editor/preview_playback_controls.dart';
import 'package:pam_punk_studio/src/editor/source_audio_button.dart';
import 'package:pam_punk_studio/src/editor/timeline_header.dart';
import 'package:pam_punk_studio/src/editor/trim_controls.dart';

import 'punk_glyph_finder.dart';

void main() {
  for (final theme in [Themes.light, Themes.dark]) {
    testWidgets(
      'the ${theme.brightness.name} panel keeps the timeline mounted when tools wrap',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final crop = CropController();
        addTearDown(crop.dispose);
        const track = ValueKey('filmstrip');
        var starts = 0;
        Element? timeline;
        // Panel widths after subtracting the gallery and workspace margins.
        for (final (width, scale, showEdit, singleRow) in [
          (1284.0, 1.0, false, true),
          (916.0, 1.0, false, false),
          (1004.0, 1.0, false, true),
          (976.0, 1.0, false, true),
          (975.0, 1.0, false, false),
          (452.0, 2.0, true, false),
          (1284.0, 1.5, true, false),
        ]) {
          tester.view.physicalSize = Size(width, 640);
          final panel = ClipPlaybackPanel(
            header: TimelineHeader(
              onEdit: () {},
              showEdit: showEdit,
              loading: false,
              layerCount: 3,
              sourceAudio: SourceAudioButton(muted: false, onChanged: (_) {}),
              crop: CropControls(controller: crop, enabled: true),
              trimControls: TrimControls(
                onSetStart: () => starts++,
                onSetEnd: () {},
                onReset: () {},
              ),
            ),
            timeline: const SizedBox(key: track, height: 64),
            buildTransport: (tools) => PreviewTransport(
              volume: const SizedBox(width: 149, height: 34),
              speed: const Text('1×'),
              clock: const PreviewPosition(
                position: Duration(seconds: 15),
                duration: Duration(hours: 2),
                edited: false,
                compact: true,
              ),
              playing: false,
              onTogglePlayback: () {},
              onPreviousFrame: () {},
              onNextFrame: () {},
              onCopyFrame: () {},
              onExpand: () {},
              tools: tools,
            ),
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: panel,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final strip = find.byKey(track);
          timeline ??= tester.element(strip);
          expect(tester.element(strip), same(timeline));
          final keys = tester.getRect(find.byType(PreviewTransport));
          expect(keys.height, 44);
          expect(tester.getCenter(findPunkGlyph(PunkGlyph.play)), keys.center);
          final tools = tester.getRect(find.byType(TimelineTools));
          expect(
            find.byType(EditVideoButton),
            showEdit ? findsOneWidget : findsNothing,
          );
          if (singleRow) {
            expect(tools.center.dy, keys.center.dy);
            expect(tester.getTopLeft(strip).dy, keys.bottom + 10);
          } else {
            expect(tools.top, greaterThanOrEqualTo(keys.bottom));
            expect(tools.bottom, lessThan(tester.getTopLeft(strip).dy));
          }
          final before = starts;
          await tester.tap(findPunkGlyph(PunkGlyph.trimStart));
          expect(starts, before + 1);
        }
      },
    );
  }
}
