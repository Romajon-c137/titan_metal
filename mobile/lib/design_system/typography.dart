import 'package:flutter/material.dart';

/// Rubik — заголовки и ключевые цифры; Nunito — основной текст.
class AppTextStyles {
  static TextTheme textTheme(Color ink, Color secondary) {
    final display = TextStyle(fontFamily: 'Rubik', color: ink, height: 1.2);
    final body = TextStyle(fontFamily: 'Nunito', color: ink, height: 1.35);
    return TextTheme(
      displayLarge: display.copyWith(fontSize: 28, fontWeight: FontWeight.w800),
      displayMedium:
          display.copyWith(fontSize: 24, fontWeight: FontWeight.w800),
      headlineLarge:
          display.copyWith(fontSize: 22, fontWeight: FontWeight.w700),
      headlineMedium:
          display.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
      titleLarge: display.copyWith(fontSize: 17, fontWeight: FontWeight.w700),
      titleMedium: body.copyWith(fontSize: 16, fontWeight: FontWeight.w800),
      titleSmall: body.copyWith(fontSize: 14, fontWeight: FontWeight.w800),
      bodyLarge: body.copyWith(fontSize: 16, fontWeight: FontWeight.w500),
      bodyMedium: body.copyWith(fontSize: 14, fontWeight: FontWeight.w500),
      bodySmall: body.copyWith(
          fontSize: 12, fontWeight: FontWeight.w500, color: secondary),
      labelLarge: body.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
      labelMedium: body.copyWith(
          fontSize: 12, fontWeight: FontWeight.w700, color: secondary),
      labelSmall: body.copyWith(
          fontSize: 11, fontWeight: FontWeight.w700, color: secondary),
    );
  }
}
