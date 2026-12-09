import 'package:material_ui/material_ui.dart';

ThemeData updaterTheme([Brightness brightness = Brightness.dark]) {
  final dark = brightness == Brightness.dark;
  final surface = dark ? const Color(0xFF101126) : const Color(0xFFF2F0FB);
  final violet = dark ? const Color(0xFFA58AFF) : const Color(0xFF5834BF);
  final cyan = dark ? const Color(0xFF56E6FF) : const Color(0xFF007487);
  final onSurface = dark ? const Color(0xFFF7F4FF) : const Color(0xFF201A36);
  const lime = Color(0xFFD6FA58);
  const onLime = Color(0xFF1B2307);
  final theme = ThemeData(
    useMaterial3: false,
    colorScheme:
        ColorScheme.fromSwatch(
          primarySwatch: Colors.deepPurple,
          brightness: brightness,
        ).copyWith(
          primary: violet,
          secondary: cyan,
          surface: surface,
          onSurface: onSurface,
        ),
    scaffoldBackgroundColor: surface,
    dividerColor: dark ? const Color(0xFF353759) : const Color(0xFFDDD7EE),
    splashColor: violet.withValues(alpha: .14),
    highlightColor: violet.withValues(alpha: .08),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: violet,
      selectionColor: violet.withValues(alpha: .24),
      selectionHandleColor: violet,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(188, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: lime,
        foregroundColor: onLime,
        disabledBackgroundColor: lime.withValues(alpha: .56),
        disabledForegroundColor: onLime.withValues(alpha: .75),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        shape: BeveledRectangleBorder(
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(9),
            bottomLeft: Radius.circular(9),
          ),
          side: dark
              ? BorderSide.none
              : const BorderSide(color: Color(0x90466309)),
        ),
      ),
    ),
  );
  return theme.copyWith(
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      width: 420,
      insetPadding: const EdgeInsets.only(bottom: 16),
      backgroundColor: theme.accentSubtle,
      contentTextStyle: theme.textTheme.bodyMedium?.copyWith(
        color: theme.textColorPrimary,
        height: 1.4,
      ),
      actionTextColor: theme.accentColor,
      closeIconColor: theme.textColorSecondary,
      shape: BeveledRectangleBorder(
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(9),
          bottomLeft: Radius.circular(9),
        ),
        side: BorderSide(color: theme.accentColor.withValues(alpha: 0.65)),
      ),
    ),
  );
}

extension UpdaterColors on ThemeData {
  bool get dark => brightness == Brightness.dark;
  Color get textColorPrimary => colorScheme.onSurface;
  Color get textColorSecondary =>
      dark ? const Color(0xFFB2B4D4) : const Color(0xFF5C5570);
  Color get surfaceSecondary => dark ? const Color(0xFF181A35) : Colors.white;
  Color get surfaceTertiary =>
      dark ? const Color(0xFF222443) : const Color(0xFFF7F5FE);
  Color get border => dividerColor;
  Color get accentColor => colorScheme.primary;
  Color get accentSubtle =>
      dark ? const Color(0xFF2B2550) : const Color(0xFFF0EAFF);
  Color get positiveColor =>
      dark ? const Color(0xFFD6FA58) : const Color(0xFF466309);

  BoxDecoration get cardDecoration => BoxDecoration(
    color: surfaceSecondary,
    border: Border.all(color: border, width: .5),
    borderRadius: BorderRadius.circular(8),
  );
}
