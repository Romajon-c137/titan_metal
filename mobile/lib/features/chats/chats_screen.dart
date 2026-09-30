import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/router.dart';
import '../../core/fake/fake_backend.dart';
import '../../core/models/models.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/empty_state.dart';
import '../../design_system/widgets/loader.dart';

class ChatsScreen extends ConsumerWidget {
  const ChatsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(fakeBackendChangesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Чаты')),
      body: FutureBuilder<List<Conversation>>(
        future: ref.watch(fakeBackendProvider).conversations(),
        builder: (_, snap) {
          if (snap.connectionState != ConnectionState.done) return const AppLoader();
          final list = snap.data ?? const [];
          if (list.isEmpty) {
            return const EmptyState(
              title: 'Пока нет доступных чатов',
              subtitle: 'Сотруднику виден чат клиента только его активного заказа.',
              icon: Icons.chat_bubble_outline,
            );
          }
          return ListView.separated(
            itemCount: list.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final c = list[i];
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: AppColors.primarySoft,
                  child: Text(c.title.characters.first, style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700)),
                ),
                title: Text(c.title),
                subtitle: Text(c.lastMessagePreview, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (c.lastMessageAt != null)
                      Text(DateFormat('HH:mm').format(c.lastMessageAt!), style: Theme.of(context).textTheme.bodySmall),
                    if (c.unreadCount > 0) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                        alignment: Alignment.center,
                        child: Text('${c.unreadCount}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ],
                ),
                onTap: () => context.push(AppRoutes.chat(c.id)),
              );
            },
          );
        },
      ),
    );
  }
}
