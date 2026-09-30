import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/errors/problem.dart';
import '../../core/fake/fake_backend.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/empty_state.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/status_badge.dart';

class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});

  @override
  ConsumerState<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends ConsumerState<OrdersScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _statuses = const [OrderStatus.newOrder, OrderStatus.inProgress, OrderStatus.review, OrderStatus.completed];
  int? _districtFilter;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: _statuses.length, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    ref.watch(fakeBackendChangesProvider);
    final backend = ref.watch(fakeBackendProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Заказы'),
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: _statuses.map((s) => Tab(text: s.label)).toList(),
        ),
      ),
      floatingActionButton: session.isAdmin
          ? FloatingActionButton.extended(
              onPressed: () => context.push(AppRoutes.createOrder),
              icon: const Icon(Icons.add),
              label: const Text('Новый заказ'),
            )
          : null,
      body: TabBarView(
        controller: _tabs,
        children: _statuses.map((status) {
          return FutureBuilder<List<Order>>(
            future: backend.listOrders(statuses: {status}, districtId: _districtFilter),
            builder: (ctx, snap) {
              if (snap.connectionState != ConnectionState.done) return const AppLoader();
              if (snap.hasError) return AppErrorView(message: (snap.error as Problem).userMessage);
              final list = snap.data ?? const [];
              return Column(
                children: [
                  _DistrictFilter(
                    selected: _districtFilter,
                    onChanged: (v) => setState(() => _districtFilter = v),
                  ),
                  Expanded(
                    child: list.isEmpty
                        ? EmptyState(title: 'В разделе «${status.label}» пусто')
                        : ListView.separated(
                            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l, vertical: AppSpacing.m),
                            itemCount: list.length,
                            separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.m),
                            itemBuilder: (_, i) => OrderCard(order: list[i]),
                          ),
                  ),
                ],
              );
            },
          );
        }).toList(),
      ),
    );
  }
}

class _DistrictFilter extends ConsumerWidget {
  const _DistrictFilter({required this.selected, required this.onChanged});
  final int? selected;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FutureBuilder<List<District>>(
      future: ref.watch(fakeBackendProvider).districts(),
      builder: (_, snap) {
        final districts = snap.data ?? const <District>[];
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l, vertical: AppSpacing.s),
          child: Row(
            children: [
              ChoiceChip(label: const Text('Все районы'), selected: selected == null, onSelected: (_) => onChanged(null)),
              const SizedBox(width: 8),
              ...districts.map((d) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(d.name),
                      selected: selected == d.id,
                      onSelected: (_) => onChanged(d.id),
                    ),
                  )),
            ],
          ),
        );
      },
    );
  }
}

class OrderCard extends StatelessWidget {
  const OrderCard({super.key, required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadii.medium),
      onTap: () => context.push(AppRoutes.orderDetails(order.id)),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('Заказ #${order.number}', style: text.labelMedium),
                  const Spacer(),
                  _statusBadge(order.status),
                  if (order.isExtra == true) ...[
                    const SizedBox(width: 6),
                    const StatusBadge(label: 'Дополнительный', tone: BadgeTone.warning, dense: true),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Text(order.title, style: text.titleMedium),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.place_outlined, size: 16, color: AppColors.inkTertiary),
                  const SizedBox(width: 4),
                  Text('Район: ${order.district.name}', style: text.bodyMedium),
                  if (order.isFull && order.address != null) ...[
                    const SizedBox(width: 4),
                    Expanded(child: Text('· ${order.address!}', style: text.bodyMedium, overflow: TextOverflow.ellipsis)),
                  ],
                ],
              ),
              if (order.isFull && order.contact != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const CircleAvatar(
                      radius: 14,
                      backgroundColor: AppColors.surface2,
                      child: Icon(Icons.person_outline, size: 16, color: AppColors.inkSecondary),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(order.contact!.displayName, style: text.titleSmall),
                          if (order.contact!.primaryPhone != null)
                            Text(order.contact!.primaryPhone!, style: text.bodySmall),
                        ],
                      ),
                    ),
                    if (order.conversationId != null)
                      IconButton(
                        onPressed: () => context.push(AppRoutes.chat(order.conversationId!)),
                        icon: const Icon(Icons.chat_bubble_outline),
                        tooltip: 'Открыть чат',
                      ),
                  ],
                ),
              ],
              if (order.pendingRequestKinds != null && order.pendingRequestKinds!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: order.pendingRequestKinds!
                      .map((k) => StatusBadge(label: 'Запрос: ${k.label}', tone: BadgeTone.warning, dense: true))
                      .toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusBadge(OrderStatus s) {
    final tone = switch (s) {
      OrderStatus.newOrder => BadgeTone.primary,
      OrderStatus.inProgress => BadgeTone.warning,
      OrderStatus.review => BadgeTone.neutral,
      OrderStatus.completed => BadgeTone.success,
      OrderStatus.cancelled => BadgeTone.danger,
    };
    return StatusBadge(label: s.label, tone: tone, dense: true);
  }
}
