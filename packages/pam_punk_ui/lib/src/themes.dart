import 'package:material_ui/material_ui.dart';

import 'punk_input_border.dart';

class Themes {
  static const fontFamily = 'packages/pam_punk_ui/Chakra Petch Studio';

  static final light = _theme(
    brightness: Brightness.light,
    surface: const Color(0xFFF2F0FB),
    divider: const Color(0xFFDDD7EE),
    violet: const Color(0xFF5834BF),
    cyan: const Color(0xFF007487),
    onAccent: Colors.white,
  );

  static final dark = _theme(
    brightness: Brightness.dark,
    surface: const Color(0xFF101126),
    divider: const Color(0xFF353759),
    violet: const Color(0xFFA58AFF),
    cyan: const Color(0xFF56E6FF),
    onAccent: const Color(0xFF101126),
  );

  static const _lime = Color(0xFFD6FA58);

  static ThemeData _theme({
    required Brightness brightness,
    required Color surface,
    required Color divider,
    required Color violet,
    required Color cyan,
    required Color onAccent,
  }) {
    final scheme =
        ColorScheme.fromSwatch(
          primarySwatch: Colors.deepPurple,
          brightness: brightness,
          backgroundColor: surface,
        ).copyWith(
          primary: violet,
          onPrimary: onAccent,
          secondary: cyan,
          onSecondary: onAccent,
          surface: surface,
          onSurface: brightness == Brightness.dark
              ? const Color(0xFFF7F4FF)
              : const Color(0xFF201A36),
        );
    final theme = ThemeData(
      useMaterial3: false,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: surface,
      dividerColor: divider,
      splashColor: violet.withValues(alpha: 0.14),
      highlightColor: violet.withValues(alpha: 0.08),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: violet,
        selectionColor: violet.withValues(alpha: 0.24),
        selectionHandleColor: violet,
      ),
    );
    return theme.copyWith(
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: theme.inputBackground,
        hoverColor: Colors.transparent,
        isDense: true,
        hintStyle: TextStyle(color: theme.textColorSecondary, fontSize: 14),
        border: WidgetStateInputBorder.resolveWith((states) {
          final focused = states.contains(WidgetState.focused);
          final color = switch (states) {
            _ when states.contains(WidgetState.disabled) => theme.border,
            _ when states.contains(WidgetState.error) => scheme.error,
            _ when focused => violet,
            _ when states.contains(WidgetState.hovered) =>
              theme.textColorDisabled,
            _ => Color.lerp(theme.border, theme.textColorSecondary, .16)!,
          };
          return PunkInputBorder(
            borderSide: BorderSide(color: color, width: focused ? 1.5 : 1),
          );
        }),
      ),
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
}

extension ThemeExt on ThemeData {
  Color get textColorPrimary =>
      dark ? const Color(0xFFF7F4FF) : const Color(0xFF201A36);

  bool get dark => brightness == Brightness.dark;

  Color get textColorSecondary =>
      dark ? const Color(0xFFB2B4D4) : const Color(0xFF5C5570);

  Color get textColorDisabled =>
      dark ? const Color(0xFF777694) : const Color(0xFFA099B1);

  Color get surfacePrimary => colorScheme.surface;

  Color get surfaceSecondary => dark ? const Color(0xFF181A35) : Colors.white;

  Color get surfaceTertiary =>
      dark ? const Color(0xFF222443) : const Color(0xFFF7F5FE);

  Color get galleryCardSurface =>
      dark ? const Color(0xFF1F213E) : surfaceSecondary;

  Color get galleryCoverSurface =>
      dark ? inputBackground : const Color(0xFFE0DBF1);

  Color get gallerySectionToggleSurface =>
      dark ? surfaceTertiary : const Color(0xFFD9D1F3);

  Color get inputBackground =>
      dark ? const Color(0xFF12132C) : const Color(0xFFF2EFFA);

  Color get border => dividerColor;

  Color get borderActive => accentColor;

  Color get accentColor => colorScheme.primary;

  Color get accentSubtle =>
      dark ? const Color(0xFF2B2550) : const Color(0xFFF0EAFF);

  Color get positiveColor => dark ? Themes._lime : const Color(0xFF466309);

  Color get positiveSubtle =>
      dark ? const Color(0xFF353E2B) : const Color(0xFFEFF7DA);

  // Layer bars on the editor timeline. Each type keeps at least 4.5:1
  // against the track and row surfaces in both themes. Time edits use
  // `colorScheme.secondary`.
  Color get layerTextColor => accentColor;

  Color get layerStickerColor =>
      dark ? const Color(0xFFFF7AC0) : const Color(0xFFB0266F);

  Color get layerSoundColor =>
      dark ? const Color(0xFFFFB04A) : const Color(0xFF9A4A00);

  Color get layerEffectColor => positiveColor;

  Color get buttonColorPrimary => Themes._lime;

  Color get buttonTextColorPrimary => const Color(0xFF1B2307);

  Color get buttonColorSecondary => dark ? surfaceTertiary : Colors.white;

  Color get buttonColorAlternative =>
      dark ? const Color(0xFF2B2D51) : const Color(0xFFEDE9F9);

  Color get textColorPrimaryInverted => colorScheme.onPrimary;

  List<BoxShadow> get cardShadow => [
    BoxShadow(
      color: dark
          ? Colors.black.withValues(alpha: 0.24)
          : const Color(0xFF2D185C).withValues(alpha: 0.08),
      offset: const Offset(0, 8),
      blurRadius: 20,
    ),
  ];

  BoxDecoration get cardDecoration => BoxDecoration(
    color: surfaceSecondary,
    border: Border.all(
      color: border,
      width: 0.5,
      strokeAlign: BorderSide.strokeAlignOutside,
    ),
    borderRadius: BorderRadius.circular(8),
    boxShadow: cardShadow,
  );
}
