import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'l10n/app_localizations.dart';
import 'src/editor.dart';
import 'src/listener_ui/themes.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  var customFrame = false;
  if (Platform.isWindows) {
    try {
      await windowManager.ensureInitialized();
      final locale = basicLocaleListResolution(
        WidgetsBinding.instance.platformDispatcher.locales,
        AppLocalizations.supportedLocales,
      );
      final l10n = await AppLocalizations.delegate.load(locale);
      await windowManager.setTitle(l10n.appTitle);
      await windowManager.setMinimumSize(const Size(480, 420));
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
      customFrame = true;
    } catch (error) {
      debugPrint('Could not enable the custom window frame: $error');
    }
  }

  final viaDiscord = args.isNotEmpty && args.first == '--send-via-discord';
  final paths = viaDiscord ? args.skip(1) : args;
  runApp(
    LinaApp(
      source: paths.firstOrNull,
      viaDiscord: viaDiscord,
      customFrame: customFrame,
    ),
  );
}

class LinaApp extends StatelessWidget {
  const LinaApp({
    super.key,
    this.source,
    this.viaDiscord = false,
    this.customFrame = false,
  });

  final String? source;
  final bool viaDiscord;
  final bool customFrame;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: Themes.light,
      darkTheme: Themes.dark,
      home: ClipEditor(
        initialSource: source,
        initialDiscordMode: viaDiscord,
        customFrame: customFrame,
      ),
    );
  }
}
