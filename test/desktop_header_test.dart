import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/desktop_header.dart';

void main() {
  testWidgets('window controls use Material Icons and follow native events', (
    tester,
  ) async {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return call.method == 'isMaximized' ? false : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) =>
            DesktopFrame(customFrame: true, child: child!),
        home: const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();

    final minimize = find.byTooltip('Minimize');
    final maximize = find.byTooltip('Maximize');
    final restore = find.byTooltip('Restore down');
    final close = find.byTooltip('Close');
    final title = find.text('PAM PUNK STUDIO');
    expect(
      find.ancestor(of: title, matching: find.byType(Material)),
      findsOneWidget,
    );
    expect(
      DefaultTextStyle.of(tester.element(title)).style.decoration,
      isNot(TextDecoration.underline),
    );

    void expectIcon(Finder control, IconData icon) {
      expect(
        find.descendant(of: control, matching: find.byIcon(icon)),
        findsOneWidget,
      );
    }

    Future<void> sendWindowEvent(String event) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('onEvent', {'eventName': event}),
        ),
        null,
      );
      await tester.pumpAndSettle();
    }

    expectIcon(minimize, Icons.remove);
    expectIcon(maximize, Icons.open_in_full);
    expectIcon(close, Icons.close);
    expect(restore, findsNothing);

    await tester.tap(minimize);
    await tester.tap(maximize);
    await sendWindowEvent('maximize');
    expectIcon(restore, Icons.filter_none);
    expect(maximize, findsNothing);

    await tester.tap(restore);
    await sendWindowEvent('unmaximize');
    expectIcon(maximize, Icons.open_in_full);
    expect(restore, findsNothing);

    await tester.tap(close);
    expect(methods, [
      'isMaximized',
      'minimize',
      'maximize',
      'unmaximize',
      'close',
    ]);
  });
}
