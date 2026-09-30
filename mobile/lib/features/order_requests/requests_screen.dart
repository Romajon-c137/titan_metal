import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/router.dart';
import '../../core/errors/problem.dart';
import '../../core/fake/fake_backend.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/empty_state.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/status_badge.dart';

class RequestsScreen extends ConsumerStatefulWidget {
  const RequestsScreen({super.key});

  @override
  ConsumerState<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends ConsumerState<RequestsScreen> {
  RequestStatus? _filter = RequestStatus.pending;

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    ref.watch(fakeBackendChangesProvider);
    final backend = ref.watch(fakeBackendProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Запросы'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l, vertical: AppSpacing.s),
            child: Row(
              children: [
                ChoiceChip(label: const Text('Все'), selected: _filter == null, onSelected: (_) => setState(() => _filter = null)),
                const SizedBox(width: 8),
                ...RequestStatus.values.map((s) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(s.label),
                        selected: _filter == s,
                        onSelected: (_) => setState(() => _filter = s),
                      ),
                    )),
              ],
            ),
          ),
        ),
      ),
      body: FutureBuilder<List<OrderRequest>>(
        future: backend.listRequests(statuses: _filter == null ? null : {_filter!}),
        builder: (_, snap) {
          if (snap.connectionState != ConnectionState.done) return const AppLoader();
          if (snap.hasError) return AppErrorView(message: (snap.error as Problem).userMessage);
          final list = snap.data ?? const [];
          if (list.isEmpty) {
            return EmptyState(
              title: session.isAdmin ? 'Запросов от сотрудников нет' : 'У вас нет запросов',
              subtitle: 'Запросы отправляются из карточки заказа',
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l, vertical: AppSpacing.m),
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.m),
            itemBuilder: (_, i) => RequestCard(request: list[i]),
          );
        },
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
                  StatusBadge(label: request.kind.label, tone: BadgeTone.primary, dense: true),
                  const SizedBox(width: 6),
                  StatusBadge(label: request.status.label, tone: tone, dense: true),
                  const Spacer(),
                  Text(DateFormat('dd.MM HH:mm').format(request.createdAt), style: text.bodySmall),
                ],
              ),
              const SizedBox(height: 8),
              Text('Заказ #${request.order.number} · ${request.order.title}', style: text.titleMedium),
              const SizedBox(height: 4),
              Text('От ${request.author.fullName}', style: text.bodySmall),
              if (request.comment.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(request.comment, style: text.bodyMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
