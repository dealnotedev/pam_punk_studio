import 'package:material_ui/material_ui.dart';

import 'punk_input_border.dart';
import 'punk_slider.dart';
import 'punk_surface.dart';

class Themes {
  static const fontFamily = 'packages/pam_punk_ui/Chakra Petch Studio';

  static final light = _theme(
    brightness: Brightness.light,
    surface: const Color(0xFFE7E9F4),
    divider: const Color(0xFFC6CBE0),
    violet: const Color(0xFF6240CE),
    cyan: const Color(0xFF006A79),
    onAccent: Colors.white,
  );

  static final dark = _theme(
    brightness: Brightness.dark,
    surface: const Color(0xFF25283E),
    divider: const Color(0xFF40445F),
    violet: const Color(0xFFB49BFF),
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
              : const Color(0xFF242443),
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
    final light = PunkLighting.of(brightness);
    return theme.copyWith(
      sliderTheme: SliderThemeData(
        activeTrackColor: violet,
        inactiveTrackColor: theme.inputBackground,
        thumbColor: theme.surfaceTertiary,
        overlayColor: violet.withValues(alpha: .14),
        trackHeight: 6,
        trackShape: PunkSliderTrack(light),
        thumbShape: PunkSliderThumb(light),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.onSurface,
          borderRadius: BorderRadius.circular(10),
        ),
        textStyle: TextStyle(
          fontSize: 13,
          color: scheme.surface,
          fontWeight: FontWeight.w600,
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: theme.inputBackground,
        hoverColor: Colors.transparent,
        isDense: true,
        hintStyle: TextStyle(color: theme.textColorSecondary, fontSize: 14),
        border: WidgetStateInputBorder.resolveWith((states) {
          final disabled = states.contains(WidgetState.disabled);
          final error = states.contains(WidgetState.error);
          final focused = states.contains(WidgetState.focused);
          return PunkInputBorder(
            lighting: light,
            depth: disabled
                ? -.4
                : states.contains(WidgetState.hovered)
                ? -1
                : -.8,
            borderSide: !disabled && (focused || error)
                ? BorderSide(color: error ? scheme.error : violet, width: 1.5)
                : BorderSide.none,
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }
}

extension ThemeExt on ThemeData {
  Color get textColorPrimary =>
      dark ? const Color(0xFFF7F4FF) : const Color(0xFF242443);

  bool get dark => brightness == Brightness.dark;

  Color get textColorSecondary =>
      dark ? const Color(0xFFB3B8D4) : const Color(0xFF565C76);

  Color get textColorDisabled =>
      dark ? const Color(0xFF8B91B2) : const Color(0xFF78819F);

  Color get surfacePrimary => colorScheme.surface;

  Color get surfaceSecondary => surfacePrimary;

  Color get surfaceTertiary =>
      dark ? const Color(0xFF30334D) : const Color(0xFFF0F2FC);

  Color get galleryCardSurface => surfacePrimary;

  Color get galleryCoverSurface =>
      dark ? inputBackground : const Color(0xFFD8DDEA);

  Color get gallerySectionToggleSurface =>
      dark ? surfaceTertiary : const Color(0xFFDBDFEE);

  Color get inputBackground =>
      dark ? const Color(0xFF202237) : const Color(0xFFE1E4F1);

  Color get border => dividerColor;

  Color get borderActive => accentColor;

  Color get accentColor => colorScheme.primary;

  Color get accentSubtle =>
      dark ? const Color(0xFF302A52) : const Color(0xFFE1DDF7);

  Color get positiveColor => dark ? Themes._lime : const Color(0xFF466309);

  Color get positiveSubtle =>
      dark ? const Color(0xFF353E2B) : const Color(0xFFEFF7DA);

  // Layer bars on the editor timeline. Each type keeps at least 4.5:1
  // against the track and row surfaces in both themes. Time edits use
  // `colorScheme.secondary`.
  Color get layerTextColor => accentColor;

  Color get layerStickerColor =>
      dark ? const Color(0xFFFF7AC0) : const Color(0xFFA01B62);

  Color get layerSoundColor =>
      dark ? const Color(0xFFFFB04A) : const Color(0xFF8D4200);

  Color get layerEffectColor => positiveColor;

  Color get buttonColorPrimary => Themes._lime;

  Color get buttonTextColorPrimary => const Color(0xFF1B2307);

  Color get buttonColorSecondary => surfacePrimary;

  Color get buttonColorAlternative =>
      dark ? const Color(0xFF343855) : const Color(0xFFDDE1EF);

  Color get textColorPrimaryInverted => colorScheme.onPrimary;

  List<BoxShadow> get cardShadow =>
      PunkLighting.of(brightness).shadows(PunkDepth.panel.height);

  BoxDecoration get cardDecoration => BoxDecoration(
    color: surfacePrimary,
    borderRadius: BorderRadius.circular(18),
    boxShadow: cardShadow,
  );
}
