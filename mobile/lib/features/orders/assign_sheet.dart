import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/data/backend_provider.dart';
import '../../core/models/models.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/empty_state.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/master_group_badge.dart';
import '../../design_system/widgets/status_badge.dart';

class AssignSheet extends ConsumerWidget {
  const AssignSheet({super.key, required this.order});
  final Order order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (_, scroll) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l),
        child: FutureBuilder<List<Employee>>(
          future:
              ref.watch(backendProvider).employees(workGroup: order.workGroup),
          builder: (_, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const AppLoader();
            }
            final list = snap.data ?? const [];
            if (list.isEmpty) return const EmptyState(title: 'Нет сотрудников');
            return ListView.separated(
              controller: scroll,
              itemCount: list.length + 1,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Назначить исполнителя',
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 4),
                        MasterGroupBadge(group: order.workGroup, dense: true),
                      ],
                    ),
                  );
                }
                final e = list[i - 1];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: e.isBusy
                        ? AppColors.warningSoft
                        : AppColors.successSoft,
                    child: Icon(e.isBusy ? Icons.hourglass_bottom : Icons.check,
                        color: e.isBusy ? AppColors.warning : AppColors.success,
                        size: 20),
                  ),
                  title: Text(e.fullName),
                  subtitle: Text(e.phone),
                  trailing: e.isBusy
                      ? StatusBadge(
                          label: e.activeOrderIds.length == 1
                              ? '1 заказ в работе'
                              : '${e.activeOrderIds.length} заказа в работе',
                          tone: BadgeTone.warning,
                          dense: true,
                        )
                      : const StatusBadge(
                          label: 'Свободен',
                          tone: BadgeTone.success,
                          dense: true),
                  onTap:
                      e.isBusy ? null : () => Navigator.of(context).pop(e.id),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
