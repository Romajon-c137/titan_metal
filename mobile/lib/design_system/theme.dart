import 'package:flutter/material.dart';

import 'tokens.dart';
import 'typography.dart';

ThemeData buildLightTheme() {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: AppColors.primary,
    brightness: Brightness.light,
    primary: AppColors.primary,
    onPrimary: Colors.white,
    secondary: AppColors.primarySoft,
    onSecondary: AppColors.primary,
    surface: AppColors.surface,
    onSurface: AppColors.ink,
    error: AppColors.danger,
    onError: Colors.white,
  );
  return _base(colorScheme,
      ink: AppColors.ink,
      secondary: AppColors.inkSecondary,
      background: AppColors.surface2);
}

ThemeData buildDarkTheme() {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: AppColors.primary,
    brightness: Brightness.dark,
    primary: AppColors.primary,
    onPrimary: Colors.white,
    secondary: AppColors.primary.withOpacity(0.16),
    onSecondary: AppColors.primary,
    surface: AppColors.surfaceDark,
    onSurface: AppColors.inkDark,
    error: AppColors.danger,
    onError: Colors.white,
  );
  return _base(colorScheme,
      ink: AppColors.inkDark,
      secondary: AppColors.inkDarkSecondary,
      background: AppColors.surfaceDark2);
}

ThemeData _base(ColorScheme scheme,
    {required Color ink, required Color secondary, required Color background}) {
  final textTheme = AppTextStyles.textTheme(ink, secondary);
  final isDark = scheme.brightness == Brightness.dark;
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    useMaterial3: true,
    textTheme: textTheme,
    primaryTextTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: ink,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardTheme(
      color: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.medium),
        side: BorderSide(color: isDark ? AppColors.lineDark : AppColors.line),
      ),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationTheme(
      hintStyle: WidgetStateTextStyle.resolveWith((states) => TextStyle(
            color: states.contains(WidgetState.focused)
                ? Colors.transparent
                : secondary,
          )),
      filled: true,
      fillColor: scheme.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.medium),
        borderSide:
            BorderSide(color: isDark ? AppColors.lineDark : AppColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.medium),
        borderSide:
            BorderSide(color: isDark ? AppColors.lineDark : AppColors.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.medium),
        borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(AppSpacing.touch),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.medium)),
        textStyle: textTheme.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(AppSpacing.touch),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.medium)),
        side: BorderSide(color: isDark ? AppColors.lineDark : AppColors.line),
        foregroundColor: ink,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
          foregroundColor: AppColors.primary, textStyle: textTheme.labelLarge),
    ),
    dividerTheme: DividerThemeData(
        color: isDark ? AppColors.lineDark : AppColors.line,
        thickness: 1,
        space: 1),
    chipTheme: ChipThemeData(
      backgroundColor: isDark ? AppColors.surfaceDark2 : AppColors.surface2,
      selectedColor: AppColors.primarySoft,
      side: BorderSide(color: isDark ? AppColors.lineDark : AppColors.line),
      labelStyle: textTheme.labelMedium!.copyWith(color: ink),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.small)),
    ),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      backgroundColor: scheme.surface,
      selectedItemColor: AppColors.primary,
      unselectedItemColor: secondary,
      showSelectedLabels: true,
      showUnselectedLabels: true,
      type: BottomNavigationBarType.fixed,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: AppColors.primarySoft,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      labelTextStyle: WidgetStatePropertyAll(textTheme.labelSmall),
      height: 68,
    ),
    dialogTheme: DialogTheme(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.large)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(AppRadii.large)),
      ),
      showDragHandle: true,
    ),
  );
}
