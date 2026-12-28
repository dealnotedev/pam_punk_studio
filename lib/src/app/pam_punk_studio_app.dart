import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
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
  LicenseRegistry.addLicense(() async* {
    for (final entry in const {
      'Chakra Petch': 'packages/pam_punk_ui/assets/fonts/chakra_petch/OFL.txt',
      'Noto Color Emoji': 'assets/fonts/noto_emoji/OFL.txt',
      'Unicode Emoji and CLDR': 'assets/emoji/LICENSE.txt',
    }.entries) {
      final license = await rootBundle.loadString(entry.value);
      yield LicenseEntryWithLineBreaks([entry.key], license);
    }
  });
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

  final settings = await pendingSettings;
  final editor = ClipEditor(
    key: ObjectKey(settings),
    settings: settings,
    initialSource: args.firstOrNull,
  );
  runApp(
    PamPunkStudioApp(
      settings: settings,
      customFrame: customFrame,
      home: Platform.isWindows
          ? UpdateNotice(service: const UpdateService(), child: editor)
          : editor,
    ),
  );
}

class PamPunkStudioApp extends StatelessWidget {
  const PamPunkStudioApp({
    super.key,
    required this.settings,
    required this.home,
    this.customFrame = false,
  });

  final AppSettings settings;
  final Widget home;
  final bool customFrame;

  Future<void> _changeTheme(ThemeMode mode) async {
    try {
      await settings.setThemeMode(mode);
    } catch (error) {
      debugPrint('Could not save the theme: $error');
    }
  }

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
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: settings.themeMode,
      builder: (context, mode, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        onGenerateTitle: (context) => context.l10n.appTitle,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        themeMode: mode,
        themeAnimationStyle: AnimationStyle.noAnimation,
        theme: Themes.light,
        darkTheme: Themes.dark,
        builder: (context, child) => VideoRecycleArea(
          binLabel: context.l10n.videoRecycleBin,
          releaseLabel: context.l10n.videoRecycleRelease,
          moveLabel: context.l10n.videoMoveTo,
          previousFoldersLabel: context.l10n.videoMovePreviousFolders,
          nextFoldersLabel: context.l10n.videoMoveNextFolders,
          cancelLabel: MaterialLocalizations.of(context).cancelButtonLabel,
          child: DesktopFrame(
            customFrame: customFrame,
            themeMode: mode,
            onThemeModeChanged: _changeTheme,
            onOpenExports: Platform.isWindows
                ? () => _openExportFolder(context)
                : null,
            child: child!,
          ),
        ),
        home: home,
      ),
    );
  }
}
