import 'package:flutter/material.dart';

import '../tokens.dart';

enum BadgeTone { neutral, primary, success, warning, danger }

class StatusBadge extends StatelessWidget {
  const StatusBadge(
      {super.key,
      required this.label,
      this.tone = BadgeTone.neutral,
      this.dense = false});

  final String label;
  final BadgeTone tone;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _colors(tone);
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: dense ? 8 : 10, vertical: dense ? 3 : 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadii.small),
      ),
      child: Text(
        label,
        style: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(color: fg, fontWeight: FontWeight.w800),
      ),
    );
  }

  (Color, Color) _colors(BadgeTone tone) {
    switch (tone) {
      case BadgeTone.primary:
        return (AppColors.primarySoft, AppColors.primary);
      case BadgeTone.success:
        return (AppColors.successSoft, AppColors.success);
      case BadgeTone.warning:
        return (AppColors.warningSoft, AppColors.warning);
      case BadgeTone.danger:
        return (AppColors.dangerSoft, AppColors.danger);
      case BadgeTone.neutral:
        return (AppColors.surface2, AppColors.inkSecondary);
    }
  }
}
