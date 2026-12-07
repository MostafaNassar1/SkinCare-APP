import 'package:flutter/material.dart';

import 'app_colors.dart';

/// The app's single theme (light only: decided 2026-12-02). Every standard Flutter component is
/// styled here, so screens never set colours or sizes themselves.
ThemeData buildAppTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.light,
    primary: AppColors.teal,
    onPrimary: Colors.white,
    primaryContainer: AppColors.mist,
    onPrimaryContainer: AppColors.tealDark,
    secondary: AppColors.tealDark,
    onSecondary: Colors.white,
    secondaryContainer: AppColors.mist,
    onSecondaryContainer: AppColors.tealDark,
    tertiary: AppColors.peach,
    onTertiary: AppColors.ink,
    tertiaryContainer: AppColors.peachSoft,
    onTertiaryContainer: AppColors.peachText,
    error: AppColors.alert,
    onError: Colors.white,
    errorContainer: AppColors.alertSoft,
    onErrorContainer: AppColors.alert,
    surface: AppColors.surface,
    onSurface: AppColors.ink,
    onSurfaceVariant: AppColors.muted,
    surfaceContainerLowest: AppColors.surface,
    surfaceContainerLow: AppColors.background,
    surfaceContainer: AppColors.background,
    surfaceContainerHigh: AppColors.neutralSoft,
    surfaceContainerHighest: AppColors.neutralSoft,
    outline: AppColors.line,
    outlineVariant: AppColors.line,
    shadow: Colors.black,
    scrim: Color(0x730E1413),
    inverseSurface: AppColors.ink,
    onInverseSurface: Colors.white,
    inversePrimary: AppColors.mist,
  );

  final text = appTextTheme();
  const radius12 = BorderRadius.all(Radius.circular(12));
  const radius14 = BorderRadius.all(Radius.circular(14));

  OutlineInputBorder field(Color color) => OutlineInputBorder(
    borderRadius: radius12,
    borderSide: BorderSide(color: color, width: 1.5),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: AppText.family,
    textTheme: text,
    scaffoldBackgroundColor: AppColors.background,
    // at least 48 px touch targets (accessibility principle, deck slide 3)
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
    extensions: const [AppPalette.standard],
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.background,
      foregroundColor: AppColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge!.copyWith(fontSize: 18),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.teal,
        foregroundColor: Colors.white,
        disabledBackgroundColor: const Color(0xFFE6ECEA),
        disabledForegroundColor: const Color(0xFF7D8C89),
        minimumSize: const Size.fromHeight(52),
        shape: const RoundedRectangleBorder(borderRadius: radius14),
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.teal,
        backgroundColor: Colors.white,
        minimumSize: const Size.fromHeight(52),
        side: const BorderSide(color: AppColors.teal, width: 1.5),
        shape: const RoundedRectangleBorder(borderRadius: radius14),
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.teal,
        minimumSize: const Size(48, 44),
        textStyle: text.labelLarge,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      // help and error lines wrap instead of ending in "…" with large text (Step 9.2)
      helperMaxLines: 5,
      errorMaxLines: 5,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      hintStyle: text.bodyLarge!.copyWith(color: AppColors.muted),
      labelStyle: text.bodyMedium!.copyWith(
        color: AppColors.muted,
        fontWeight: FontWeight.w600,
      ),
      helperStyle: text.bodySmall!.copyWith(
        color: AppColors.muted,
        fontSize: 12.5,
      ),
      errorStyle: text.bodySmall!.copyWith(
        color: AppColors.alert,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      border: field(AppColors.line),
      enabledBorder: field(AppColors.line),
      focusedBorder: field(AppColors.teal),
      errorBorder: field(AppColors.alert),
      focusedErrorBorder: field(AppColors.alert),
      disabledBorder: field(AppColors.neutralSoft),
    ),
    cardTheme: const CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(18)),
        side: BorderSide(color: AppColors.line),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: AppColors.teal,
      checkmarkColor: Colors.white,
      // Material 3 chips ignore secondaryLabelStyle: the selected (teal) chip needs white text
      labelStyle: text.labelMedium!.copyWith(
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.white
              : AppColors.ink,
        ),
      ),
      secondaryLabelStyle: text.labelMedium!.copyWith(color: Colors.white),
      side: const BorderSide(color: AppColors.line, width: 1.5),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 6),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.teal
            : AppColors.neutral,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
      side: const BorderSide(color: Color(0xFF8A9996), width: 2),
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.teal
            : Colors.transparent,
      ),
    ),
    radioTheme: const RadioThemeData(
      fillColor: WidgetStatePropertyAll(AppColors.teal),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.mist,
      height: 70,
      elevation: 0,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => text.labelSmall!.copyWith(
          color: states.contains(WidgetState.selected)
              ? AppColors.tealDark
              : AppColors.muted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? AppColors.tealDark
              : AppColors.muted,
        ),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: AppColors.teal,
      foregroundColor: Colors.white,
      shape: CircleBorder(),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: AppColors.neutral,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
      ),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyLarge,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      contentTextStyle: text.bodyMedium!.copyWith(
        color: Colors.white,
        fontSize: 14,
      ),
      actionTextColor: AppColors.mist,
      shape: const RoundedRectangleBorder(borderRadius: radius14),
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.line,
      thickness: 1,
      space: 1,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.teal,
      linearTrackColor: Color(0xFFE3EAE8),
      circularTrackColor: AppColors.mist,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: AppColors.teal,
      titleTextStyle: text.bodyLarge!.copyWith(fontWeight: FontWeight.w600),
      subtitleTextStyle: text.bodyMedium!.copyWith(color: AppColors.muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: Colors.white,
        selectedForegroundColor: AppColors.ink,
        backgroundColor: const Color(0xFFE9EFED),
        foregroundColor: AppColors.muted,
        side: BorderSide.none,
        textStyle: text.titleSmall,
      ),
    ),
  );
}

/// Text sizes of the approved design. Body and labels in Figtree; the big titles in Lora, a serif
/// (design v2, approved 2026-12-03): `headlineLarge` (welcome, splash) and `headlineMedium` (screen
/// titles). Both fonts are bundled (SIL OFL), never fetched at runtime.
abstract final class AppText {
  static const family = 'Figtree';
  static const serif = 'Lora';
}

TextTheme appTextTheme() {
  TextStyle style(double size, double height, FontWeight weight) => TextStyle(
    fontFamily: AppText.family,
    fontSize: size,
    height: height / size,
    fontWeight: weight,
    color: AppColors.ink,
    letterSpacing: 0,
  );
  return TextTheme(
    // big serif title, e.g. "Your daily skin ritual" on the welcome screen
    headlineLarge: style(
      32,
      38,
      FontWeight.w400,
    ).copyWith(fontFamily: AppText.serif),
    // screen title, e.g. "Create your account" (serif, design v2)
    headlineMedium: style(
      28,
      34,
      FontWeight.w400,
    ).copyWith(fontFamily: AppText.serif),
    // section title, e.g. "Your skin profile"
    titleLarge: style(20, 26, FontWeight.w700),
    // card title, e.g. "Acne"
    titleMedium: style(16, 22, FontWeight.w700),
    titleSmall: style(14, 20, FontWeight.w600),
    // body text
    bodyLarge: style(15, 22, FontWeight.w400),
    // help text (muted colour is added where it is used)
    bodyMedium: style(13, 18, FontWeight.w400),
    // fine print: disclaimers, credits
    bodySmall: style(11.5, 16, FontWeight.w400),
    // buttons
    labelLarge: style(16, 22, FontWeight.w700),
    // chips and tags
    labelMedium: style(13.5, 18, FontWeight.w600),
    // tab labels
    labelSmall: style(11.5, 16, FontWeight.w600),
  );
}

/// Colours Flutter's ColorScheme has no slot for: `AppPalette.of(context).warn`.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.muted,
    required this.line,
    required this.mist,
    required this.peach,
    required this.peachSoft,
    required this.peachText,
    required this.success,
    required this.successSoft,
    required this.warn,
    required this.warnSoft,
    required this.alert,
    required this.alertSoft,
    required this.neutral,
    required this.neutralSoft,
  });

  static const standard = AppPalette(
    muted: AppColors.muted,
    line: AppColors.line,
    mist: AppColors.mist,
    peach: AppColors.peach,
    peachSoft: AppColors.peachSoft,
    peachText: AppColors.peachText,
    success: AppColors.success,
    successSoft: AppColors.successSoft,
    warn: AppColors.warn,
    warnSoft: AppColors.warnSoft,
    alert: AppColors.alert,
    alertSoft: AppColors.alertSoft,
    neutral: AppColors.neutral,
    neutralSoft: AppColors.neutralSoft,
  );

  final Color muted;
  final Color line;
  final Color mist;
  final Color peach;
  final Color peachSoft;
  final Color peachText;
  final Color success;
  final Color successSoft;
  final Color warn;
  final Color warnSoft;
  final Color alert;
  final Color alertSoft;
  final Color neutral;
  final Color neutralSoft;

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ?? standard;

  @override
  AppPalette copyWith() => this; // one fixed palette (light theme only)

  @override
  AppPalette lerp(AppPalette? other, double t) => this;
}
