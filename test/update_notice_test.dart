import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/desktop_header.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/app/updates/update_notice.dart';
import 'package:pam_punk_studio/src/app/updates/update_service.dart';

Map<String, Object?> _release({
  String tag = 'v0.2.0',
  bool prerelease = false,
}) => {
  'tag_name': tag,
  'prerelease': prerelease,
  'assets': [
    {
      'name': 'update.zip',
      'size': 1024,
      'digest': 'sha256:${'a' * 64}',
      'browser_download_url':
          'https://github.com/dealnotedev/pam_punk_studio/releases/download/$tag/update.zip',
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pam_punk_studio/update');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'checks only installations with an updater and offers newer stable ZIPs',
    () async {
      var installedVersion = '0.1.0+1';
      var update = _release();
      var requests = 0;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => installedVersion,
      );
      final service = UpdateService(
        fetchRelease: () async {
          requests++;
          return update;
        },
      );

      expect(await service.check(), 'v0.2.0');

      update = _release(tag: '0.1.0');
      expect(await service.check(), isNull);

      update = _release(tag: '0.1.0+2');
      expect(await service.check(), '0.1.0+2');

      update = _release(prerelease: true);
      expect(await service.check(), isNull);

      update = _release()
        ..['assets'] = [
          {'name': 'update.zip', 'size': 1024},
        ];
      expect(await service.check(), isNull);

      installedVersion = 'invalid';
      expect(await service.check(), isNull);
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      expect(await service.check(), isNull);
      expect(requests, 5);
    },
  );

  testWidgets(
    'the notice stays at the bottom and releases its space when dismissed',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 420);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      var launches = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getAppVersion') return '0.1.0+1';
        expect(call.method, 'openUpdater');
        expect(call.arguments, {'theme': 'dark'});
        if (++launches == 1) throw PlatformException(code: 'UPDATER_LAUNCH');
        return null;
      });

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: Themes.dark,
          builder: (context, child) =>
              DesktopFrame(customFrame: false, child: child!),
          home: UpdateNotice(
            service: UpdateService(fetchRelease: () async => _release()),
            child: const Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(width: double.infinity, height: 1000),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Version v0.2.0 is available'), findsOneWidget);

      final open = find.text('Open updater');
      final error = find.text('Could not open the updater. Try again.');
      final workspace = find.byType(Scaffold);
      final banner = find
          .ancestor(
            of: find.text('Version v0.2.0 is available'),
            matching: find.byType(Material),
          )
          .first;
      void expectBottomBanner(double height) {
        expect(tester.getBottomLeft(banner).dy, height);
        expect(
          tester.getBottomLeft(workspace).dy,
          tester.getTopLeft(banner).dy,
        );
      }

      expectBottomBanner(420);
      final scrollView = find.byType(SingleChildScrollView);
      final scrollable = find.descendant(
        of: scrollView,
        matching: find.byType(Scrollable),
      );
      await tester.drag(scrollView, const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(0),
      );
      expectBottomBanner(420);

      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(error, findsOneWidget);
      expectBottomBanner(420);

      tester.view.physicalSize = const Size(1000, 650);
      await tester.pumpAndSettle();
      expectBottomBanner(650);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(error, findsNothing);
      expect(launches, 2);

      await tester.tap(find.byTooltip('Dismiss update notice'));
      await tester.pumpAndSettle();
      expect(open, findsNothing);
      expect(tester.getBottomLeft(workspace).dy, 650);
      expect(tester.takeException(), isNull);
    },
  );
}
