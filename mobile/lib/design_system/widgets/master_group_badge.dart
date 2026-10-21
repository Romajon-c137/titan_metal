import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../tokens.dart';

class MasterGroupBadge extends StatelessWidget {
  const MasterGroupBadge({super.key, required this.group, this.dense = false});

  final MasterGroup group;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final (soft, color) = switch (group) {
      MasterGroup.primary => (AppColors.primarySoft, AppColors.primary),
      MasterGroup.street => (AppColors.streetGroupSoft, AppColors.streetGroup),
      MasterGroup.workshop => (
          AppColors.workshopGroupSoft,
          AppColors.workshopGroup
        ),
    };
    final background = Theme.of(context).brightness == Brightness.dark
        ? color.withOpacity(0.18)
        : soft;

    return Container(
      key: ValueKey('master-group-${group.wire}'),
      padding: EdgeInsets.symmetric(
          horizontal: dense ? 8 : 10, vertical: dense ? 3 : 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.groups_outlined, size: dense ? 13 : 14, color: color),
          const SizedBox(width: 4),
          Text(
            group.label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                ),
          ),
        ],
      ),
    );
  }
}
