import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../editor/editor.dart';
import '../media/video_engine.dart';
import '../platform/windows/windows_explorer.dart';
import 'app_settings.dart';
import 'desktop_header.dart';
import 'ui/localized_failure.dart';
import 'ui/themes.dart';
import 'ui/video_recycle_drag.dart';
import 'updates/update_notice.dart';
import 'updates/update_service.dart';

Future<void> runPamPunkStudio(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final pendingSettings = AppSettings.load();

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

  runApp(
    PamPunkStudioApp(
      settings: await pendingSettings,
      source: args.firstOrNull,
      customFrame: customFrame,
      updateService: Platform.isWindows ? const UpdateService() : null,
    ),
  );
}

class PamPunkStudioApp extends StatelessWidget {
  const PamPunkStudioApp({
    super.key,
    required this.settings,
    this.source,
    this.customFrame = false,
    this.updateService,
  });

  final AppSettings settings;
  final String? source;
  final bool customFrame;
  final UpdateService? updateService;

  Future<void> _openExportFolder(BuildContext context) async {
    try {
      await WindowsExplorer.openDirectory(VideoEngine.exportDirectory);
    } catch (error) {
      if (!context.mounted) return;
      final l10n = context.l10n;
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
    final editor = ClipEditor(
      key: ObjectKey(settings),
      settings: settings,
      initialSource: source,
    );
    final service = updateService;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => context.l10n.appTitle,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      themeMode: ThemeMode.dark,
      theme: Themes.light,
      darkTheme: Themes.dark,
      builder: (context, child) => VideoRecycleArea(
        binLabel: context.l10n.videoRecycleBin,
        releaseLabel: context.l10n.videoRecycleRelease,
        child: DesktopFrame(
          customFrame: customFrame,
          onOpenExports: Platform.isWindows
              ? () => _openExportFolder(context)
              : null,
          child: child!,
        ),
      ),
      home: service == null
          ? editor
          : UpdateNotice(service: service, child: editor),
    );
  }
}
