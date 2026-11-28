import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/router.dart';
import '../../core/errors/problem.dart';
import '../../core/data/backend_provider.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import '../../core/time/bishkek_time.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/empty_state.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/status_badge.dart';
import '../../design_system/widgets/money_field.dart';
import '../../design_system/widgets/staff_avatar.dart';

class RequestsScreen extends ConsumerStatefulWidget {
  const RequestsScreen({super.key});

  @override
  ConsumerState<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends ConsumerState<RequestsScreen> {
  RequestStatus? _filter = RequestStatus.pending;
  Future<List<Object>>? _future;

  Future<List<Object>> _load(bool admin) async {
    final backend = ref.read(backendProvider);
    final results = await Future.wait<Object>([
      backend.listRequests(statuses: _filter == null ? null : {_filter!}),
      if (admin && (_filter == null || _filter == RequestStatus.pending))
        backend.listOrders(statuses: {OrderStatus.review}),
    ]);
    return [
      if (results.length > 1) ...(results[1] as List<Order>),
      ...(results[0] as List<OrderRequest>),
    ];
  }

  Future<void> _refreshNow(bool admin) async {
    final backend = ref.read(backendProvider);
    backend.invalidateCache('requests:');
    backend.invalidateCache('orders:');
    final future = _load(admin);
    setState(() => _future = future);
    await future;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    ref.listen(backendChangesProvider, (_, __) {
      setState(() => _future = null);
    });

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 0,
        automaticallyImplyLeading: false,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.l, vertical: AppSpacing.s),
            child: Row(
              children: [
                ChoiceChip(
                    label: const Text('Все'),
                    selected: _filter == null,
                    onSelected: (_) => setState(() {
                          _filter = null;
                          _future = null;
                        })),
                const SizedBox(width: 8),
                ...RequestStatus.values.map((s) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(s.label),
                        selected: _filter == s,
                        onSelected: (_) => setState(() {
                          _filter = s;
                          _future = null;
                        }),
                      ),
                    )),
              ],
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () => _refreshNow(session.isAdmin),
        child: FutureBuilder<List<Object>>(
          future: _future ??= _load(session.isAdmin),
          builder: (_, snap) {
            if (!snap.hasData && snap.connectionState != ConnectionState.done)
              return const AppLoader();
            if (snap.hasError)
              return AppErrorView(
                  message: snap.error is Problem
                      ? (snap.error as Problem).userMessage
                      : 'Не удалось загрузить запросы');
            final list = snap.data ?? const [];
            if (list.isEmpty) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  EmptyState(
                    title: session.isAdmin
                        ? 'Нет запросов и заказов на проверке'
                        : 'У вас нет запросов',
                    subtitle: 'Запросы отправляются из карточки заказа',
                  ),
                ],
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.l, vertical: AppSpacing.m),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.m),
              itemBuilder: (_, i) => list[i] is Order
                  ? ReviewOrderCard(order: list[i] as Order)
                  : RequestCard(request: list[i] as OrderRequest),
            );
          },
        ),
      ),
    );
  }
}

class RequestCard extends StatelessWidget {
  const RequestCard({super.key, required this.request});
  final OrderRequest request;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tone = switch (request.status) {
      RequestStatus.pending => BadgeTone.warning,
      RequestStatus.approved => BadgeTone.success,
      RequestStatus.rejected => BadgeTone.danger,
      RequestStatus.withdrawn => BadgeTone.neutral,
      RequestStatus.expired => BadgeTone.neutral,
    };
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.medium),
        onTap: () => context.push(AppRoutes.requestDetails(request.id)),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StatusBadge(
                      label: request.kind.label,
                      tone: BadgeTone.primary,
                      dense: true),
                  const SizedBox(width: 6),
                  StatusBadge(
                      label: request.status.label, tone: tone, dense: true),
                  const Spacer(),
                  Text(
                      DateFormat('dd.MM HH:mm')
                          .format(bishkekTime(request.createdAt)),
                      style: text.bodySmall),
                ],
              ),
              const SizedBox(height: 8),
              Text('Заказ #${request.order.number} · ${request.order.title}',
                  style: text.titleMedium),
              const SizedBox(height: 4),
              Row(children: [
                StaffAvatar(
                    name: request.author.fullName,
                    photo: request.author.photo,
                    radius: 12),
                const SizedBox(width: 7),
                Expanded(
                    child: Text('От ${request.author.fullName}',
                        style: text.bodySmall)),
              ]),
              if (request.comment.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(request.comment,
                    style: text.bodyMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ReviewOrderCard extends StatelessWidget {
  const ReviewOrderCard({super.key, required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.medium),
          onTap: () => context.push(AppRoutes.orderDetails(order.id)),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.l),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const StatusBadge(
                  label: 'Работа завершена · На проверке',
                  tone: BadgeTone.warning),
              const SizedBox(height: 12),
              Text('№${order.number} · ${order.title}',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              if (order.assignee != null)
                Row(children: [
                  StaffAvatar(
                      name: order.assignee!.fullName,
                      photo: order.assignee!.photo,
                      radius: 15),
                  const SizedBox(width: 8),
                  Text(order.assignee!.fullName),
                ])
              else
                const Text('Сотрудник'),
              if (order.finalAmount != null)
                Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                        'Окончательная сумма: ${formatMoney(order.finalAmount)}')),
              const SizedBox(height: 8),
              const Row(children: [
                Icon(Icons.photo_library_outlined, size: 18),
                SizedBox(width: 8),
                Expanded(child: Text('Проверить фотоотчёт и одобрить')),
                Icon(Icons.chevron_right)
              ]),
            ]),
          ),
        ),
      );
}
