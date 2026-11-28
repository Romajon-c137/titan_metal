import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/errors/problem.dart';
import '../../core/data/backend_provider.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import '../../core/time/bishkek_time.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/empty_state.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/master_group_badge.dart';
import '../../design_system/widgets/status_badge.dart';
import '../../design_system/widgets/staff_avatar.dart';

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
  final _completedSearch = TextEditingController();
  Timer? _searchDebounce;
  String _completedQuery = '';
  final _futures = <OrderStatus, Future<List<Order>>>{};

  @override
  void initState() {
    super.initState();
    _tabs =
        TabController(length: _statuses.length, vsync: this, initialIndex: 0);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _completedSearch.dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _onCompletedSearchChanged(String value) {
    _searchDebounce?.cancel();
    if (value.trim().isNotEmpty) {
      // Search always covers the complete archive, independently of filters.
      _districtFilter = null;
      _masterFilter = null;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      setState(() {
        _completedQuery = value.trim();
        _futures.remove(OrderStatus.completed);
      });
    });
    setState(() {});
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
          final completedTab = status == OrderStatus.completed;
          return Column(children: [
            if (onlyNewTab)
              _DistrictFilter(
                  selected: _districtFilter,
                  onChanged: (value) => setState(() {
                        _districtFilter = value;
                        _futures.remove(OrderStatus.newOrder);
                      })),
            if (completedTab)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.l, AppSpacing.m, AppSpacing.l, 0),
                child: TextField(
                  controller: _completedSearch,
                  onChanged: _onCompletedSearchChanged,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Поиск по всем завершённым заказам',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _completedSearch.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Очистить поиск',
                            onPressed: () {
                              _completedSearch.clear();
                              _onCompletedSearchChanged('');
                            },
                            icon: const Icon(Icons.close),
                          ),
                  ),
                ),
              ),
            Expanded(
                child: FutureBuilder<List<Order>>(
              future: _futures.putIfAbsent(
                  status,
                  () => completedTab && _completedQuery.isNotEmpty
                      ? backend.searchCompletedOrders(_completedQuery)
                      : backend.listOrders(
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
                    ? allOrders.toList()
                    : allOrders
                        .where((order) => order.assignee?.id == selectedMaster)
                        .toList();
                if (onlyNewTab) {
                  list.sort((left, right) {
                    final byCreated = left.createdAt.compareTo(right.createdAt);
                    return byCreated != 0
                        ? byCreated
                        : left.id.compareTo(right.id);
                  });
                }

                if (!showMasterFilter && allOrders.isEmpty) {
                  if (completedTab && _completedQuery.isNotEmpty) {
                    return const EmptyState(
                        title: 'По вашему запросу ничего не найдено');
                  }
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
                              itemBuilder: (_, i) => OrderCard(
                                order: list[i],
                                searchQuery:
                                    completedTab ? _completedQuery : '',
                              ),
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
  const OrderCard({super.key, required this.order, this.searchQuery = ''});
  final Order order;
  final String searchQuery;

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
                    child: _HighlightedText(
                      text: order.title,
                      query: widget.searchQuery,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s),
                  _HighlightedText(
                    text: '#${order.number}',
                    query: widget.searchQuery,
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
                  _DistrictChip(
                      name: order.district.name,
                      searchQuery: widget.searchQuery),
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
                          _HighlightedText(
                              text: order.contact!.displayName,
                              query: widget.searchQuery,
                              style: text.titleMedium),
                          if (order.contact!.primaryPhone != null)
                            _HighlightedText(
                                text: order.contact!.primaryPhone!,
                                query: widget.searchQuery,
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
                    StaffAvatar(
                        name: order.assignee!.fullName,
                        photo: order.assignee!.photo,
                        radius: 13),
                    const SizedBox(width: 8),
                    Expanded(
                        child: _HighlightedText(
                            text: 'Мастер: ${order.assignee!.fullName}',
                            query: widget.searchQuery,
                            style: text.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w600))),
                  ]),
                ),
              ],
              if (widget.searchQuery.isNotEmpty)
                ..._searchDetails(order, widget.searchQuery).map(
                  (entry) => Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _HighlightedText(
                      text: '${entry.$1}: ${entry.$2}',
                      query: widget.searchQuery,
                      style: text.bodySmall,
                    ),
                  ),
                ),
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
  const _DistrictChip({required this.name, this.searchQuery = ''});
  final String name;
  final String searchQuery;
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
          _HighlightedText(
            text: name,
            query: searchQuery,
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

List<(String, String)> _searchDetails(Order order, String query) {
  final values = <(String, String)>[
    ('Группа', order.workGroup.label),
    if (order.isExtra == true) ('Тип', 'Дополнительный'),
    if ((order.description ?? '').isNotEmpty) ('Описание', order.description!),
    if ((order.address ?? '').isNotEmpty) ('Адрес', order.address!),
    if (order.createdBy != null) ('Создал', order.createdBy!.fullName),
    if (order.totalAmount != null) ('Сумма', '${order.totalAmount} сом'),
    if (order.advanceAmount != null) ('Аванс', '${order.advanceAmount} сом'),
    if (order.employeeAmount != null)
      ('Сотруднику', '${order.employeeAmount} сом'),
    if (order.finalAmount != null)
      ('Итоговая сумма', '${order.finalAmount} сом'),
    if ((order.lastReturnReason ?? '').isNotEmpty)
      ('Причина возврата', order.lastReturnReason!),
    ('Создан', bishkekTime(order.createdAt).toString()),
    if (order.updatedAt != null)
      ('Обновлён', bishkekTime(order.updatedAt!).toString()),
    if (order.takenAt != null) ('Взят', bishkekTime(order.takenAt!).toString()),
    if (order.submittedAt != null)
      ('Отправлен', bishkekTime(order.submittedAt!).toString()),
    if (order.completedAt != null)
      ('Завершён', bishkekTime(order.completedAt!).toString()),
  ];
  return values
      .where((entry) => _searchValueMatches('${entry.$1}: ${entry.$2}', query))
      .toList();
}

bool _searchValueMatches(String value, String query) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return false;
  if (value.toLowerCase().contains(normalized)) return true;
  final digits = normalized.replaceAll(RegExp(r'\D'), '');
  return digits.length >= 3 &&
      value.replaceAll(RegExp(r'\D'), '').contains(digits);
}

class _HighlightedText extends StatelessWidget {
  const _HighlightedText({
    required this.text,
    required this.query,
    this.style,
    this.maxLines,
    this.overflow = TextOverflow.clip,
  });

  final String text;
  final String query;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow overflow;

  @override
  Widget build(BuildContext context) {
    final needle = query.trim();
    if (needle.isEmpty) {
      return Text(text, style: style, maxLines: maxLines, overflow: overflow);
    }
    final matches = RegExp(RegExp.escape(needle), caseSensitive: false)
        .allMatches(text)
        .toList();
    if (matches.isEmpty) {
      if (_searchValueMatches(text, needle)) {
        return Text(
          text,
          style: style?.copyWith(
                color: Colors.black,
                backgroundColor: Colors.yellow,
                fontWeight: FontWeight.w700,
              ) ??
              const TextStyle(
                color: Colors.black,
                backgroundColor: Colors.yellow,
                fontWeight: FontWeight.w700,
              ),
          maxLines: maxLines,
          overflow: overflow,
        );
      }
      return Text(text, style: style, maxLines: maxLines, overflow: overflow);
    }
    final spans = <TextSpan>[];
    var position = 0;
    for (final match in matches) {
      if (match.start > position) {
        spans.add(TextSpan(text: text.substring(position, match.start)));
      }
      spans.add(TextSpan(
        text: text.substring(match.start, match.end),
        style: const TextStyle(
          color: Colors.black,
          backgroundColor: Colors.yellow,
          fontWeight: FontWeight.w700,
        ),
      ));
      position = match.end;
    }
    if (position < text.length) {
      spans.add(TextSpan(text: text.substring(position)));
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}
