import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import '../../l10n/app_localizations.dart';
import '../editor/editor.dart';
import '../media/video_engine.dart';
import '../platform/windows/windows_explorer.dart';
import 'desktop_header.dart';
import 'ui/localized_failure.dart';
import 'ui/themes.dart';

Future<void> runPamPunkStudio(List<String> args) async {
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

  runApp(PamPunkStudioApp(source: args.firstOrNull, customFrame: customFrame));
}

class PamPunkStudioApp extends StatelessWidget {
  const PamPunkStudioApp({super.key, this.source, this.customFrame = false});

  final String? source;
  final bool customFrame;

  Future<void> _openExportFolder(BuildContext context) async {
    try {
      await WindowsExplorer.openDirectory(VideoEngine.exportDirectory);
    } catch (error) {
      if (!context.mounted) return;
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l10n.openExportFolderFailed(localizedFailure(error, l10n)),
          ),
        ),
      );
    }
  }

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
      themeMode: ThemeMode.dark,
      theme: Themes.light,
      darkTheme: Themes.dark,
      builder: (context, child) => DesktopFrame(
        customFrame: customFrame,
        onOpenExports: Platform.isWindows
            ? () => _openExportFolder(context)
            : null,
        child: child!,
      ),
      home: ClipEditor(initialSource: source),
    );
  }
}
