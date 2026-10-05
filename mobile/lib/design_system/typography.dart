import 'package:flutter/material.dart';

/// Rubik — заголовки и ключевые цифры; Nunito — основной текст.
class AppTextStyles {
  static TextTheme textTheme(Color ink, Color secondary) {
    final display = TextStyle(fontFamily: 'Rubik', color: ink, height: 1.2);
    final body = TextStyle(fontFamily: 'Nunito', color: ink, height: 1.35);
    return TextTheme(
      displayLarge: display.copyWith(fontSize: 28, fontWeight: FontWeight.w700),
      displayMedium:
          display.copyWith(fontSize: 24, fontWeight: FontWeight.w700),
      headlineLarge:
          display.copyWith(fontSize: 22, fontWeight: FontWeight.w600),
      headlineMedium:
          display.copyWith(fontSize: 18, fontWeight: FontWeight.w600),
      titleLarge: display.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
      titleMedium: body.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
      titleSmall: body.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
      bodyLarge: body.copyWith(fontSize: 16, fontWeight: FontWeight.w400),
      bodyMedium: body.copyWith(fontSize: 14, fontWeight: FontWeight.w400),
      bodySmall: body.copyWith(
          fontSize: 12, fontWeight: FontWeight.w400, color: secondary),
      labelLarge: body.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
      labelMedium: body.copyWith(
          fontSize: 12, fontWeight: FontWeight.w600, color: secondary),
      labelSmall: body.copyWith(
          fontSize: 11, fontWeight: FontWeight.w600, color: secondary),
    );
  }
}
