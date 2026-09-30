import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/fake/fake_backend.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/status_badge.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);
    ref.watch(fakeBackendChangesProvider);
    final backend = ref.watch(fakeBackendProvider);
    final me = session.me;
    return Scaffold(
      appBar: AppBar(title: const Text('Главная')),
      body: RefreshIndicator(
        onRefresh: () async {},
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.l),
          children: [
            _Greeting(me: me),
            const SizedBox(height: AppSpacing.l),
            FutureBuilder<OrderCounts>(
              future: backend.orderCounts(),
              builder: (_, snap) {
                final c = snap.data;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Заказы', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _StatTile(title: 'Новые', value: c?.newCount ?? 0, tone: BadgeTone.primary, onTap: () => context.push(AppRoutes.orders)),
                        _StatTile(title: 'В работе', value: c?.inProgress ?? 0, tone: BadgeTone.warning),
                        _StatTile(title: 'На проверке', value: c?.review ?? 0, tone: BadgeTone.neutral),
                        _StatTile(title: 'Завершено', value: c?.completed ?? 0, tone: BadgeTone.success),
                      ],
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: AppSpacing.xl),
            FutureBuilder<int>(
              future: backend.pendingRequestCount(),
              builder: (_, snap) => Card(
                child: ListTile(
                  leading: const CircleAvatar(backgroundColor: AppColors.warningSoft, child: Icon(Icons.assignment_late, color: AppColors.warning)),
                  title: const Text('Запросы'),
                  subtitle: Text('Ожидают решения: ${snap.data ?? 0}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push(AppRoutes.requests),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.me});
  final Me? me;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Привет, ${me?.fullName.split(' ').first ?? ''}', style: text.headlineLarge),
        const SizedBox(height: 4),
        Text(me?.role == Role.admin ? 'Администратор · ${me?.organization.name ?? ''}' : 'Сотрудник · ${me?.organization.name ?? ''}',
            style: text.bodyMedium),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.title, required this.value, required this.tone, this.onTap});
  final String title;
  final int value;
  final BadgeTone tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.of(context).size.width - AppSpacing.l * 2 - 10) / 2;
    return SizedBox(
      width: width,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.medium),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusBadge(label: title, tone: tone, dense: true),
                const SizedBox(height: 10),
                Text('$value', style: Theme.of(context).textTheme.displayLarge),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
