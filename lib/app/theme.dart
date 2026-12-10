import 'package:material_ui/material_ui.dart';

/// "Black paper" palette (0.6.0, docs/design/README.md): warm black like
/// printed ink, paper-white text and the app icon's three inks. The class
/// keeps its Ultraviolet name.
abstract final class Uv {
  static const background = Color(0xFF0C0B10);
  static const surface = Color(0xFF121118);
  static const tint = Color(0xFF1B1A23);
  static const border = Color(0xFF25232E);
  static const text = Color(0xFFF1EDE6);
  static const muted = Color(0xFF9C97A6);

  /// The icon's inks and its navy.
  static const pink = Color(0xFFEC9CC6);
  static const blue = Color(0xFF5A6FD8);
  static const orange = Color(0xFFF28C3B);
  static const navy = Color(0xFF1A1838);

  /// Play, primary buttons, progress: pink, with navy on it.
  static const accent = pink;
  static const onAccent = navy;

  /// What is playing or selected.
  static const accentText = pink;

  /// Links and text buttons.
  static const link = Color(0xFF93A3F7);

  /// The soft light around the play button.
  static const glow = [
    BoxShadow(color: Color(0x1AEC9CC6), spreadRadius: 6),
    BoxShadow(color: Color(0x73EC9CC6), blurRadius: 28),
  ];
  static const success = Color(0xFF4ADE80);
  static const warning = Color(0xFFFBBF24);
  static const error = Color(0xFFF87171);

  /// Body text font (bundled, see pubspec.yaml).
  static const bodyFont = 'Inter';

  /// Title font (bundled, see pubspec.yaml): a thin, wide-spaced serif, as
  /// on the Sonny Boy covers. Never below 18 px.
  static const titleFont = 'Cormorant Garamond';

  static const radiusControl = 8.0;
  static const radiusRow = 10.0;
  static const radiusCard = 14.0;
}

/// The inks, and what two of them give when printed on each other.
abstract final class Inks {
  static const pink = Uv.pink;
  static const blue = Uv.blue;
  static const orange = Uv.orange;
  static const all = [pink, blue, orange];

  /// Two inks printed on each other: their multiply. On a dark ground a
  /// blend mode can't show this, so overlaps are painted in this colour.
  static Color print(Color a, Color b) => Color.from(
      alpha: 1, red: a.r * b.r, green: a.g * b.g, blue: a.b * b.b);

  /// [c] darkened to [k] of its brightness (shadow figures, ink grounds).
  static Color dim(Color c, double k) =>
      Color.from(alpha: 1, red: c.r * k, green: c.g * k, blue: c.b * k);
}

/// Serif title style: light, widely spaced.
TextStyle serifTitle(double size,
        {FontWeight weight = FontWeight.w300,
        double spacing = 0.12,
        Color color = Uv.text}) =>
    TextStyle(
        fontFamily: Uv.titleFont,
        fontSize: size,
        fontWeight: weight,
        height: 1.05,
        letterSpacing: spacing * size,
        color: color);

/// Lower-case italic serif line under a title ("radwimps · your name.").
TextStyle serifSub(double size, {Color color = Uv.muted}) => TextStyle(
    fontFamily: Uv.titleFont,
    fontSize: size,
    fontStyle: FontStyle.italic,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.03 * size,
    color: color);

ThemeData buildUltravioletTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Uv.accent,
    onPrimary: Uv.onAccent,
    primaryContainer: Uv.tint,
    onPrimaryContainer: Uv.accentText,
    secondary: Uv.link,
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

  TextStyle? title(TextStyle? s, {FontWeight w = FontWeight.w300}) => s?.copyWith(
      fontFamily: Uv.titleFont,
      fontWeight: w,
      letterSpacing: (s.fontSize ?? 20) * 0.08);
  final tt = base.textTheme;
  final textTheme = tt
      .copyWith(
        displayLarge: title(tt.displayLarge),
        displayMedium: title(tt.displayMedium),
        displaySmall: title(tt.displaySmall),
        headlineLarge: title(tt.headlineLarge),
        headlineMedium: title(tt.headlineMedium),
        headlineSmall: title(tt.headlineSmall),
        titleLarge: title(tt.titleLarge, w: FontWeight.w500)
            ?.copyWith(fontSize: 24),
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
      titleTextStyle: textTheme.headlineSmall?.copyWith(fontSize: 30),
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
        foregroundColor: Uv.onAccent,
        shape: pill,
        minimumSize: const Size(0, 40),
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: Uv.accent,
        foregroundColor: Uv.onAccent,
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
        foregroundColor: Uv.link,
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
      foregroundColor: Uv.onAccent,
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
      actionTextColor: Uv.link,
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
      overlayColor: Color(0x29EC9CC6),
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
      checkColor: const WidgetStatePropertyAll(Uv.onAccent),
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
