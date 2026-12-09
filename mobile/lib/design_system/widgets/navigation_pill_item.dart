import 'package:flutter/material.dart';

class NavigationPillItem extends StatelessWidget {
  const NavigationPillItem({
    super.key,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.radius,
    required this.onTap,
    this.count = 0,
    this.fillSelected = true,
  });
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final double radius;
  final VoidCallback onTap;
  final int count;
  final bool fillSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeBg = isDark
        ? theme.colorScheme.primary.withOpacity(0.18)
        : const Color(0xFFE0EFFE);
    final activeFg = theme.colorScheme.primary;
    final idleFg = isDark ? const Color(0xFFB2BDD3) : const Color(0xFF6F7A94);
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        splashColor: activeBg,
        highlightColor: activeBg,
        child: Container(
          decoration: BoxDecoration(
            color: selected && fillSelected ? activeBg : Colors.transparent,
            borderRadius: BorderRadius.circular(radius),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: count > 0,
                label: Text(count > 99 ? '99+' : '$count'),
                child: Icon(selected ? selectedIcon : icon,
                    size: 22, color: selected ? activeFg : idleFg),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? activeFg : idleFg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
