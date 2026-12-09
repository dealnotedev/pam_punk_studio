import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'l10n/generated/updater_localizations.dart';
import 'launch_options.dart';
import 'platform/updater_host.dart';
import 'update_view_model.dart';
import 'updater_theme.dart';
import 'updater_view.dart';

void main(List<String> arguments) {
  WidgetsFlutterBinding.ensureInitialized();
  final options = LaunchOptions.parse(arguments, Platform.resolvedExecutable);
  final strings = lookupUpdaterLocalizations(const Locale('en'));
  final model = UpdateViewModel(
    directory: options.directory,
    host: WindowsUpdaterHost(
      title: strings.windowTitle,
      dark: options.themeMode == ThemeMode.dark,
    ),
  );
  runApp(UpdaterApp(model: model, themeMode: options.themeMode));
}

class UpdaterApp extends StatefulWidget {
  const UpdaterApp({required this.model, required this.themeMode, super.key});

  final UpdateViewModel model;
  final ThemeMode themeMode;

  @override
  State<UpdaterApp> createState() => _UpdaterAppState();
}

class _UpdaterAppState extends State<UpdaterApp> {
  @override
  void dispose() {
    widget.model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    onGenerateTitle: (context) => UpdaterLocalizations.of(context).windowTitle,
    supportedLocales: UpdaterLocalizations.supportedLocales,
    localizationsDelegates: const [
      UpdaterLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: updaterTheme(Brightness.light),
    darkTheme: updaterTheme(),
    themeMode: widget.themeMode,
    home: ValueListenableBuilder(
      valueListenable: widget.model.state,
      builder: (context, state, _) => UpdaterView(
        download: widget.model.download,
        state: UpdatePresentation.fromState(
          state,
          UpdaterLocalizations.of(context),
        ),
        onAction: () => unawaited(widget.model.activate()),
        onCancel: widget.model.cancel,
      ),
    ),
  );
}
