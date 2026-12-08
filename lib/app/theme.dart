import 'package:material_ui/material_ui.dart';

/// Ultraviolet palette (docs/design/README.md).
abstract final class Uv {
  static const background = Color(0xFF0F0F11);
  static const surface = Color(0xFF18181B);
  static const tint = Color(0xFF241D3D);
  static const border = Color(0xFF27272A);
  static const text = Color(0xFFFAFAFA);
  static const muted = Color(0xFFA1A1AA);
  static const accent = Color(0xFF7C5CFF);
  static const accentText = Color(0xFFA994FF);
  static const success = Color(0xFF4ADE80);
  static const warning = Color(0xFFFBBF24);
  static const error = Color(0xFFF87171);

  /// Body text font (bundled, see pubspec.yaml).
  static const bodyFont = 'Inter';

  /// Title font (bundled, see pubspec.yaml).
  static const titleFont = 'Sora';

  static const radiusControl = 8.0;
  static const radiusRow = 10.0;
  static const radiusCard = 14.0;
}

ThemeData buildUltravioletTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Uv.accent,
    onPrimary: Colors.white,
    primaryContainer: Uv.tint,
    onPrimaryContainer: Uv.accentText,
    secondary: Uv.accentText,
    onSecondary: Uv.background,
    secondaryContainer: Uv.tint,
    onSecondaryContainer: Uv.accentText,
    tertiary: Uv.success,
    onTertiary: Uv.background,
    error: Uv.error,
    onError: Uv.background,
    surface: Uv.background,
    onSurface: Uv.text,
    onSurfaceVariant: Uv.muted,
    surfaceContainerLowest: Uv.background,
    surfaceContainerLow: Uv.surface,
    surfaceContainer: Uv.surface,
    surfaceContainerHigh: Uv.surface,
    surfaceContainerHighest: Uv.border,
    outline: Uv.border,
    outlineVariant: Uv.border,
    inverseSurface: Uv.text,
    onInverseSurface: Uv.background,
    inversePrimary: Uv.accent,
    surfaceTint: Colors.transparent,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: Uv.bodyFont,
    scaffoldBackgroundColor: Uv.background,
  );

  TextStyle? title(TextStyle? s) => s?.copyWith(
      fontFamily: Uv.titleFont, fontWeight: FontWeight.w600, letterSpacing: -0.3);
  final tt = base.textTheme;
  final textTheme = tt
      .copyWith(
        displayLarge: title(tt.displayLarge),
        displayMedium: title(tt.displayMedium),
        displaySmall: title(tt.displaySmall),
        headlineLarge: title(tt.headlineLarge),
        headlineMedium: title(tt.headlineMedium),
        headlineSmall: title(tt.headlineSmall),
        titleLarge: title(tt.titleLarge),
      )
      .apply(bodyColor: Uv.text, displayColor: Uv.text);

  const pill = StadiumBorder();
  const buttonPadding = EdgeInsets.symmetric(horizontal: 18);
  // Button styles replace the theme's text style rather than merging with it,
  // so the font must be named here too (else the system font shows).
  const buttonText = TextStyle(
      fontFamily: Uv.bodyFont, fontSize: 14, fontWeight: FontWeight.w600);
  final rowShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Uv.radiusRow));
  final controlRadius = BorderRadius.circular(Uv.radiusControl);

  return base.copyWith(
    textTheme: textTheme,
    dividerColor: Uv.border,
    appBarTheme: AppBarTheme(
      backgroundColor: Uv.background,
      foregroundColor: Uv.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.headlineSmall?.copyWith(fontSize: 24),
    ),
    dividerTheme: const DividerThemeData(color: Uv.border, thickness: 1, space: 1),
    tabBarTheme: const TabBarThemeData(
      labelColor: Uv.text,
      unselectedLabelColor: Uv.muted,
      indicatorColor: Uv.accent,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Uv.border,
      labelStyle: TextStyle(fontFamily: Uv.bodyFont, fontSize: 14, fontWeight: FontWeight.w600),
      unselectedLabelStyle: TextStyle(fontFamily: Uv.bodyFont, fontSize: 14, fontWeight: FontWeight.w500),
      tabAlignment: TabAlignment.start,
    ),
    listTileTheme: ListTileThemeData(
      shape: rowShape,
      iconColor: Uv.muted,
      textColor: Uv.text,
      selectedColor: Uv.accentText,
      selectedTileColor: Uv.tint,
      subtitleTextStyle: const TextStyle(fontFamily: Uv.bodyFont, fontSize: 13, color: Uv.muted),
      leadingAndTrailingTextStyle: const TextStyle(fontFamily: Uv.bodyFont,
          fontSize: 13,
          color: Uv.muted,
          fontFeatures: [FontFeature.tabularFigures()]),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Uv.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      height: 64,
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
          size: 22,
          color: s.contains(WidgetState.selected) ? Uv.accentText : Uv.muted)),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(fontFamily: Uv.bodyFont,
          fontSize: 11,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: s.contains(WidgetState.selected) ? Uv.accentText : Uv.muted)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Uv.accent,
        foregroundColor: Colors.white,
        shape: pill,
        minimumSize: const Size(0, 40),
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: Uv.accent,
        foregroundColor: Colors.white,
        elevation: 0,
        shape: pill,
        minimumSize: const Size(0, 40),
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Uv.text,
        side: const BorderSide(color: Uv.border),
        shape: pill,
        minimumSize: const Size(0, 40),
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Uv.accentText,
        shape: pill,
        textStyle: buttonText,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: Uv.text,
        minimumSize: const Size(44, 44),
      ).copyWith(
        foregroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? Uv.accentText : Uv.text),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Uv.accent,
      foregroundColor: Colors.white,
      shape: StadiumBorder(),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Uv.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: const TextStyle(fontFamily: Uv.bodyFont, color: Uv.muted, fontSize: 14),
      labelStyle: const TextStyle(fontFamily: Uv.bodyFont, color: Uv.muted),
      prefixIconColor: Uv.muted,
      suffixIconColor: Uv.muted,
      border: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: const BorderSide(color: Uv.border)),
      enabledBorder: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: const BorderSide(color: Uv.border)),
      focusedBorder: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: const BorderSide(color: Uv.accent, width: 1.5)),
    ),
    cardTheme: CardThemeData(
      color: Uv.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Uv.radiusCard),
        side: const BorderSide(color: Uv.border),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Uv.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Uv.radiusCard),
        side: const BorderSide(color: Uv.border),
      ),
      titleTextStyle: textTheme.titleLarge,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Uv.surface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: Uv.surface,
      showDragHandle: true,
      dragHandleColor: Uv.border,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Uv.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Uv.radiusRow),
        side: const BorderSide(color: Uv.border),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Uv.surface,
      contentTextStyle: const TextStyle(fontFamily: Uv.bodyFont, color: Uv.text),
      actionTextColor: Uv.accentText,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Uv.radiusRow),
        side: const BorderSide(color: Uv.border),
      ),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: Uv.accent,
      inactiveTrackColor: Uv.border,
      thumbColor: Colors.white,
      overlayColor: Color(0x297C5CFF),
      trackHeight: 4,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: Uv.accent,
      linearTrackColor: Uv.border,
      circularTrackColor: Uv.border,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? Uv.accent : Uv.border),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? Uv.accent : Colors.transparent),
      checkColor: const WidgetStatePropertyAll(Colors.white),
      side: const BorderSide(color: Uv.muted, width: 1.5),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? Uv.accent : Uv.muted),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: Uv.border,
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: const TextStyle(
          fontFamily: Uv.bodyFont, color: Uv.text, fontSize: 12),
    ),
  );
}
