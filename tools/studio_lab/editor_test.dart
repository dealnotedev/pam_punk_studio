import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

import 'editor.dart';

void main() {
  testWidgets('Edit the clip, drag the sticker and switch Fun recipes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1040, 730);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final frames = await tester.runAsync(() async {
      final loader = FontLoader(Themes.fontFamily);
      for (final face in [
        'Regular',
        'Medium',
        'SemiBold',
        'Bold',
        'BoldItalic',
      ]) {
        loader.addFont(
          rootBundle.load(
            'packages/pam_punk_ui/assets/fonts/chakra_petch/ChakraPetch-$face.ttf',
          ),
        );
      }
      await loader.load();
      return loadClip();
    });
    final screen = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: StudioLab(frames: frames!),
      ),
    );
    await tester.pumpAndSettle();
    final canvas = find.byKey(const ValueKey('canvas'));
    final box = tester.getRect(canvas);
    Future<Uint8List> pixels({bool save = false}) async {
      await tester.pumpAndSettle();
      final boundary =
          screen.currentContext!.findRenderObject() as RenderRepaintBoundary;
      return (await tester.runAsync(() async {
        final img = await boundary.toImage();
        if (save) {
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          final file = File('build/studio_lab/editor.png');
          file.parent.createSync(recursive: true);
          file.writeAsBytesSync(png!.buffer.asUint8List());
        }
        final bytes = (await img.toByteData())!.buffer.asUint8List();
        img.dispose();
        return bytes;
      }))!;
    }

    final before = await pixels(save: true);
    await tester.dragFrom(
      box.topLeft + Offset(box.width * .71, box.height * .315),
      Offset(-box.width * .32, 40),
    );
    final after = await pixels();
    var changed = 0;
    for (var i = 0; i < after.length; i += 4) {
      if ((before[i] - after[i]).abs() > 20) changed++;
    }
    expect(
      changed,
      greaterThan(1500),
      reason: 'Dragging should move the visible art',
    );
    await tester.enterText(find.byType(EditableText), 'NEW PLAN');
    await tester.pump();
    expect(find.text('NEW PLAN'), findsOneWidget);
    bool enabled() => tester.widget<PunkSwitch>(find.byType(PunkSwitch)).value;
    await tester.tap(find.text('OOF! sticker'), warnIfMissed: false);
    await tester.pump();
    expect(enabled(), isTrue);
    await tester.tap(
      find.descendant(
        of: find.byType(PunkSwitch),
        matching: find.byType(InkWell),
      ),
    );
    await tester.pumpAndSettle();
    expect(enabled(), isFalse);
    await tester.tap(find.text('Punch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Pause'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget);
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(enabled(), isTrue);
    expect(find.text('I HAVE A PLAN'), findsOneWidget);
    tester.view.physicalSize = const Size(520, 660);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
