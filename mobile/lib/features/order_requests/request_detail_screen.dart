import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/errors/problem.dart';
import '../../core/fake/fake_backend.dart';
import '../../core/models/models.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/status_badge.dart';
import 'create_request_sheet.dart';

class RequestDetailScreen extends ConsumerStatefulWidget {
  const RequestDetailScreen({super.key, required this.requestId}) : creating = null;
  const RequestDetailScreen.creating({super.key, required CreateRequestArgs args})
      : requestId = -1,
        creating = args;

  final int requestId;
  final CreateRequestArgs? creating;

  @override
  ConsumerState<RequestDetailScreen> createState() => _RequestDetailScreenState();
}

class _RequestDetailScreenState extends ConsumerState<RequestDetailScreen> {
  @override
  Widget build(BuildContext context) {
    if (widget.creating != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Новый запрос')),
        body: CreateRequestForm(
          args: widget.creating!,
          onCreated: () {
            Navigator.of(context).pop(true);
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Запрос отправлен администратору')));
          },
        ),
      );
    }
    return _Detail(id: widget.requestId);
  }
}

class _Detail extends ConsumerStatefulWidget {
  const _Detail({required this.id});
  final int id;
  @override
  ConsumerState<_Detail> createState() => _DetailState();
}

class _DetailState extends ConsumerState<_Detail> {
  Future<OrderRequest>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _future = ref.read(fakeBackendProvider).getRequest(widget.id);
    setState(() {});
  }

  Future<void> _approve(OrderRequest r) async {
    try {
      await ref.read(fakeBackendProvider).approveRequest(r.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Запрос одобрен')));
      _load();
    } on Problem catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.userMessage)));
    }
  }

  Future<void> _reject(OrderRequest r) async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Отклонить запрос'),
        content: TextField(controller: controller, maxLines: 3, decoration: const InputDecoration(hintText: 'Причина')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Отклонить')),
        ],
      ),
    );
    if (ok != true || controller.text.trim().length < 3) return;
    try {
      await ref.read(fakeBackendProvider).rejectRequest(r.id, reason: controller.text.trim());
      _load();
    } on Problem catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.userMessage)));
    }
  }

  Future<void> _withdraw(OrderRequest r) async {
    try {
      await ref.read(fakeBackendProvider).withdrawRequest(r.id);
      _load();
    } on Problem catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.userMessage)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Запрос')),
      body: FutureBuilder<OrderRequest>(
        future: _future,
        builder: (_, snap) {
          if (snap.connectionState != ConnectionState.done) return const AppLoader();
          if (snap.hasError) return AppErrorView(message: (snap.error as Problem).userMessage);
          final r = snap.data!;
          final text = Theme.of(context).textTheme;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.l),
            children: [
              Row(children: [
                StatusBadge(label: r.kind.label, tone: BadgeTone.primary, dense: true),
                const SizedBox(width: 6),
                StatusBadge(label: r.status.label, tone: _tone(r.status), dense: true),
              ]),
              const SizedBox(height: AppSpacing.m),
              Text('Заказ #${r.order.number} · ${r.order.title}', style: text.headlineMedium),
              const SizedBox(height: 4),
              Text('От ${r.author.fullName} · ${DateFormat('dd.MM.yyyy HH:mm').format(r.createdAt)}', style: text.bodySmall),
              const SizedBox(height: AppSpacing.l),
              if (r.comment.isNotEmpty) ...[
                Text('Комментарий сотрудника', style: text.labelLarge),
                const SizedBox(height: 4),
                Text(r.comment, style: text.bodyLarge),
                const SizedBox(height: AppSpacing.l),
              ],
              if (r.changes != null && r.changes!.isNotEmpty) ...[
                Text('Что предлагает изменить', style: text.labelLarge),
                const SizedBox(height: 4),
                ...r.changes!.entries.map((e) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text('${_fieldLabel(e.key)}: ${e.value.from ?? '—'} → ${e.value.to ?? '—'}'),
                    )),
                const SizedBox(height: AppSpacing.l),
              ],
              if (r.resolvedAt != null) ...[
                Text('Решение', style: text.labelLarge),
                const SizedBox(height: 4),
                Text('${r.resolvedBy?.fullName ?? '—'} · ${DateFormat('dd.MM.yyyy HH:mm').format(r.resolvedAt!)}',
                    style: text.bodyMedium),
                if (r.resolutionComment.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(r.resolutionComment, style: text.bodyMedium),
                ],
                const SizedBox(height: AppSpacing.l),
              ],
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (r.allowedActions.contains('approve'))
                    FilledButton.icon(onPressed: () => _approve(r), icon: const Icon(Icons.check), label: const Text('Одобрить')),
                  if (r.allowedActions.contains('reject'))
                    OutlinedButton.icon(onPressed: () => _reject(r), icon: const Icon(Icons.close), label: const Text('Отклонить')),
                  if (r.allowedActions.contains('withdraw'))
                    OutlinedButton.icon(onPressed: () => _withdraw(r), icon: const Icon(Icons.undo), label: const Text('Отозвать')),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  BadgeTone _tone(RequestStatus s) => switch (s) {
        RequestStatus.pending => BadgeTone.warning,
        RequestStatus.approved => BadgeTone.success,
        RequestStatus.rejected => BadgeTone.danger,
        RequestStatus.withdrawn => BadgeTone.neutral,
        RequestStatus.expired => BadgeTone.neutral,
      };

  String _fieldLabel(String key) => switch (key) {
        'title' => 'Название',
        'description' => 'Описание',
        'address' => 'Адрес',
        'district_id' => 'Район',
        _ => key,
      };
}
