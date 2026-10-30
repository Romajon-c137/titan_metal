import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/errors/problem.dart';
import '../../core/data/backend_provider.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/empty_state.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/master_group_badge.dart';
import '../../design_system/widgets/status_badge.dart';

class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});

  @override
  ConsumerState<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends ConsumerState<OrdersScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _statuses = const [
    OrderStatus.newOrder,
    OrderStatus.inProgress,
    OrderStatus.review,
    OrderStatus.completed
  ];
  int? _districtFilter;
  int? _masterFilter;
  final _futures = <OrderStatus, Future<List<Order>>>{};

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
        length: _statuses.length,
        vsync: this,
        initialIndex: 0);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    ref.listen(backendChangesProvider, (_, __) {
      setState(_futures.clear);
    });
    final backend = ref.watch(backendProvider);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 0,
        automaticallyImplyLeading: false,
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
          final onlyNewTab = status == OrderStatus.newOrder;
          return Column(children: [
            if (onlyNewTab)
              _DistrictFilter(
                  selected: _districtFilter,
                  onChanged: (value) => setState(() {
                        _districtFilter = value;
                        _futures.remove(OrderStatus.newOrder);
                      })),
            Expanded(
                child: FutureBuilder<List<Order>>(
              future: _futures.putIfAbsent(
                  status,
                  () => backend.listOrders(
                      statuses: {status},
                      districtId: onlyNewTab ? _districtFilter : null)),
              builder: (ctx, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const AppLoader();
                }
                if (snap.hasError) {
                  return AppErrorView(
                      message: snap.error is Problem
                          ? (snap.error as Problem).userMessage
                          : 'Не удалось загрузить заказы');
                }
                final allOrders = snap.data ?? const <Order>[];
                final showMasterFilter = session.isAdmin &&
                    status == OrderStatus.inProgress &&
                    allOrders.isNotEmpty;
                final availableMasterIds = allOrders
                    .map((order) => order.assignee?.id)
                    .whereType<int>()
                    .toSet();
                final selectedMaster =
                    availableMasterIds.contains(_masterFilter)
                        ? _masterFilter
                        : null;
                final list = selectedMaster == null
                    ? allOrders
                    : allOrders
                        .where((order) => order.assignee?.id == selectedMaster)
                        .toList();

                if (!showMasterFilter && allOrders.isEmpty) {
                  return EmptyState(title: 'В разделе «${status.label}» пусто');
                }

                return Column(
                  children: [
                    if (showMasterFilter)
                      _MasterFilter(
                        orders: allOrders,
                        selected: selectedMaster,
                        onChanged: (value) =>
                            setState(() => _masterFilter = value),
                      ),
                    Expanded(
                      child: list.isEmpty
                          ? const EmptyState(
                              title: 'У этого мастера нет заказов в работе')
                          : ListView.separated(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.l,
                                  vertical: AppSpacing.m),
                              itemCount: list.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: AppSpacing.m),
                              itemBuilder: (_, i) => OrderCard(order: list[i]),
                            ),
                    ),
                  ],
                );
              },
            )),
          ]);
        }).toList(),
      ),
    );
  }
}

class _MasterFilter extends StatelessWidget {
  const _MasterFilter({
    required this.orders,
    required this.selected,
    required this.onChanged,
  });

  final List<Order> orders;
  final int? selected;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final masters = <int, String>{};
    for (final order in orders) {
      final assignee = order.assignee;
      if (assignee != null) masters[assignee.id] = assignee.fullName;
    }
    final sortedMasters = masters.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.l, vertical: AppSpacing.s),
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('Все мастера'),
            selected: selected == null,
            onSelected: (_) => onChanged(null),
          ),
          const SizedBox(width: 8),
          ...sortedMasters.map((master) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(master.value),
                  selected: selected == master.key,
                  onSelected: (_) => onChanged(master.key),
                ),
              )),
        ],
      ),
    );
  }
}

class _DistrictFilter extends ConsumerStatefulWidget {
  const _DistrictFilter({required this.selected, required this.onChanged});
  final int? selected;
  final ValueChanged<int?> onChanged;

  @override
  ConsumerState<_DistrictFilter> createState() => _DistrictFilterState();
}

class _DistrictFilterState extends ConsumerState<_DistrictFilter> {
  late final Future<List<District>> _districts;
  @override
  void initState() {
    super.initState();
    _districts = ref.read(backendProvider).districts();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<District>>(
      future: _districts,
      builder: (_, snap) {
        final districts = snap.data ?? const <District>[];
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.l, vertical: AppSpacing.s),
          child: Row(
            children: [
              ChoiceChip(
                  label: const Text('Все районы'),
                  selected: widget.selected == null,
                  onSelected: (_) => widget.onChanged(null)),
              const SizedBox(width: 8),
              ...districts.map((d) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(d.name),
                      selected: widget.selected == d.id,
                      onSelected: (_) => widget.onChanged(d.id),
                    ),
                  )),
            ],
          ),
        );
      },
    );
  }
}

class OrderCard extends ConsumerStatefulWidget {
  const OrderCard({super.key, required this.order});
  final Order order;

  @override
  ConsumerState<OrderCard> createState() => _OrderCardState();
}

class _OrderCardState extends ConsumerState<OrderCard> {
  bool _openingChat = false;

  Future<void> _openChat() async {
    if (_openingChat) return;
    setState(() => _openingChat = true);
    try {
      final conversationId = widget.order.conversationId ??
          await ref
              .read(backendProvider)
              .ensureOrderConversation(widget.order.id);
      if (mounted) await context.push(AppRoutes.chat(conversationId));
    } on Problem catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.userMessage)));
      }
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final text = Theme.of(context).textTheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadii.medium),
      onTap: () => context.push(AppRoutes.orderDetails(order.id)),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      order.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s),
                  Text(
                    '#${order.number}',
                    style: text.bodySmall?.copyWith(
                      color: AppColors.inkSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (order.isExtra == true)
                    const Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: StatusBadge(
                          label: 'Дополнительный',
                          tone: BadgeTone.warning,
                          dense: true),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _DistrictChip(name: order.district.name),
                  MasterGroupBadge(group: order.workGroup),
                ],
              ),
              if (order.isFull && order.contact != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(order.contact!.displayName,
                              style: text.titleMedium),
                          if (order.contact!.primaryPhone != null)
                            Text(order.contact!.primaryPhone!,
                                style: text.bodySmall),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _openingChat ? null : _openChat,
                      icon: _openingChat
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.chat_bubble_outline),
                      tooltip: order.conversationId == null
                          ? 'Написать клиенту'
                          : 'Открыть чат',
                    ),
                  ],
                ),
              ],
              if (order.assignee != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? AppColors.primary.withOpacity(0.14)
                        : AppColors.primarySoft.withOpacity(0.7),
                    borderRadius: BorderRadius.circular(AppRadii.small),
                  ),
                  child: Row(children: [
                    const Icon(Icons.engineering_outlined,
                        size: 18, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text('Мастер: ${order.assignee!.fullName}',
                            style: text.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w600))),
                  ]),
                ),
              ],
              if (order.pendingRequestKinds != null &&
                  order.pendingRequestKinds!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: order.pendingRequestKinds!
                      .map((k) => StatusBadge(
                          label: 'Запрос: ${k.label}',
                          tone: BadgeTone.warning,
                          dense: true))
                      .toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DistrictChip extends StatelessWidget {
  const _DistrictChip({required this.name});
  final String name;
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.primary.withOpacity(0.18)
            : AppColors.primarySoft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.place, size: 14, color: AppColors.primary),
          const SizedBox(width: 4),
          Text(
            name,
            style: const TextStyle(
                color: AppColors.primary,
                fontSize: 12,
                fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}
