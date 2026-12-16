import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/layer_slider.dart';

void main() {
  testWidgets(
    'scaled values stay on one line and the track stays still during a drag',
    (tester) async {
      final controller = CaptionController();
      addTearDown(controller.dispose);
      Future<void> show(double value) => tester.pumpWidget(
        MaterialApp(
          theme: Themes.dark,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: SizedBox(
                width: 510,
                child: LayerSlider(
                  controller: controller,
                  label: 'Fade in',
                  suffix: ' ms',
                  value: value,
                  max: 15000,
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await show(0);
      final initial = tester.getRect(find.byType(Slider));
      final lineHeight = tester.getSize(find.text('0 ms')).height;
      await show(15000);
      expect(tester.getRect(find.byType(Slider)), initial);
      expect(tester.getSize(find.text('15000 ms')).height, lineHeight);
      expect(initial.width, greaterThan(100));
    },
  );
}
