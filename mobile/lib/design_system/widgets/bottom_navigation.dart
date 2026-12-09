import 'package:flutter/material.dart';

import '../tokens.dart';
import 'navigation_pill_item.dart';

enum BottomNavIcon {
  orders(Icons.format_list_bulleted_rounded),
  calls(Icons.phone_outlined),
  chats(Icons.chat_bubble_outline),
  more(Icons.grid_view_outlined);

  const BottomNavIcon(this.materialIcon);
  final IconData materialIcon;
}

class BottomNavItem {
  const BottomNavItem({
    required this.id,
    required this.label,
    required this.icon,
    this.count = 0,
  });

  final String id;
  final String label;
  final BottomNavIcon icon;
  final int count;
}

class BottomNavigation extends StatelessWidget {
  const BottomNavigation({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
  });

  final List<BottomNavItem> items;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 6, 12, 18),
      child: Material(
        color: theme.colorScheme.surface,
        elevation: 2,
        shadowColor: theme.colorScheme.shadow.withOpacity(0.16),
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: StadiumBorder(side: BorderSide(color: theme.dividerColor)),
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xs),
            child: Row(
              children: [
                for (final item in items)
                  Expanded(
                    child: NavigationPillItem(
                      icon: item.icon.materialIcon,
                      selectedIcon: item.icon.materialIcon,
                      label: item.label,
                      selected: item.id == selected,
                      count: item.count,
                      fillSelected: false,
                      radius: AppRadii.medium,
                      onTap: () => onSelect(item.id),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
