import 'package:flutter/material.dart';

/// Дизайн-токены из docs/references/design-system.md.
class AppColors {
  const AppColors._();

  // Основные
  static const primary = Color(0xFF1D75DD);
  static const primaryHover = Color(0xFF1762BD);
  static const primarySoft = Color(0xFFE0EFFE);

  // Текст
  static const ink = Color(0xFF343D48);
  static const inkSecondary = Color(0xFF6F7A94);
  static const inkTertiary = Color(0xFF95A3BA);

  // Поверхности
  static const line = Color(0xFFE3E9F1);
  static const surface = Color(0xFFFFFFFF);
  static const surface2 = Color(0xFFF5F7FA);

  // Семантика
  static const success = Color(0xFF1F9D61);
  static const successSoft = Color(0xFFE6F6EE);
  static const danger = Color(0xFFD64545);
  static const dangerSoft = Color(0xFFFDECEC);
  static const warning = Color(0xFFB8860B);
  static const warningSoft = Color(0xFFFDF3D7);

  // Рабочие группы
  static const streetGroup = Color(0xFFC0266D);
  static const streetGroupSoft = Color(0xFFFCE7F3);
  static const workshopGroup = Color(0xFFD76A00);
  static const workshopGroupSoft = Color(0xFFFFE8CC);

  // Dark
  static const inkDark = Color(0xFFE8EDF5);
  static const inkDarkSecondary = Color(0xFFB2BDD3);
  static const surfaceDark = Color(0xFF1A1F2B);
  static const surfaceDark2 = Color(0xFF232936);
  static const lineDark = Color(0xFF2F3644);
}

class AppRadii {
  const AppRadii._();
  static const small = 8.0;
  static const medium = 12.0;
  static const large = 16.0;
}

class AppSpacing {
  const AppSpacing._();
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const touch = 44.0;
}
