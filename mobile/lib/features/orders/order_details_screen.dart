import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../app/router.dart';
import '../../core/errors/problem.dart';
import '../../core/data/backend_provider.dart';
import '../../core/data/http_backend.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import 'order_date_and_number.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/client_avatar.dart';
import '../../design_system/widgets/master_group_badge.dart';
import '../../design_system/widgets/money_field.dart';
import '../../design_system/widgets/status_badge.dart';
import '../../design_system/widgets/staff_avatar.dart';
import '../order_requests/create_request_sheet.dart';
import 'assign_sheet.dart';
import 'attachments_section.dart';
import 'submit_report_screen.dart';
import 'create_order_screen.dart';

class OrderDetailsScreen extends ConsumerStatefulWidget {
  const OrderDetailsScreen({super.key, required this.orderId});
  final int orderId;

  @override
  ConsumerState<OrderDetailsScreen> createState() => _OrderDetailsScreenState();
}

class _OrderDetailsScreenState extends ConsumerState<OrderDetailsScreen> {
  Future<Order>? _future;
  bool _openingChat = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load({bool force = false}) {
    final backend = ref.read(backendProvider);
    if (force && backend is HttpBackend) {
      backend.invalidateOrderCache(widget.orderId);
    }
    _future = backend.getOrder(widget.orderId);
    setState(() {});
  }

  Future<void> _handle(Future<Order> Function() action,
      {String? successMessage}) async {
    try {
      await action();
      if (!mounted) return;
      if (successMessage != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(successMessage)));
      }
      _load();
    } on Problem catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.userMessage)));
    }
  }

  Future<void> _openChat(Order order) async {
    if (_openingChat) return;
    setState(() => _openingChat = true);
    try {
      final conversationId = order.conversationId ??
          await ref.read(backendProvider).ensureOrderConversation(order.id);
      if (!mounted) return;
      await context.push(AppRoutes.chat(conversationId));
      if (mounted && order.conversationId == null) _load(force: true);
    } on Problem catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.userMessage)));
      }
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  Future<void> _return(int id, Order order) async {
    if (order.status == OrderStatus.completed) {
      await _reason(context, title: 'Вернуть на проверку', run: (reason) async {
        await _handle(
            () => ref
                .read(backendProvider)
                .returnOrder(id: id, reason: reason, toPool: false),
            successMessage: 'Заказ возвращён на проверку');
      });
      return;
    }
    final res = await showDialog<({String reason, bool toPool})>(
      context: context,
      builder: (_) => _ReturnDialog(),
    );
    if (res == null) return;
    _handle(
        () => ref
            .read(backendProvider)
            .returnOrder(id: id, reason: res.reason, toPool: res.toPool),
        successMessage:
            res.toPool ? 'Вернули в общий список' : 'Вернули исполнителю');
  }

  Future<void> _approve(Order order) async {
    final finalAmount = await showDialog<int>(
      context: context,
      builder: (_) => const _ApproveDialog(),
    );
    if (finalAmount == null) return;
    await _handle(
      () => ref.read(backendProvider).approveOrder(
            id: order.id,
            finalAmount: finalAmount,
          ),
      successMessage: 'Заказ завершён',
    );
  }

  Future<void> _unassign(int orderId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Снять сотрудника с заказа?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Снять'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _handle(
      () => ref.read(backendProvider).unassignOrder(id: orderId),
      successMessage: 'Сотрудник снят',
    );
  }

  Future<void> _reason(BuildContext ctx,
      {required String title,
      required Future<void> Function(String reason) run}) async {
    var reason = '';
    final formKey = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Form(
          key: formKey,
          child: TextFormField(
            onChanged: (value) => reason = value.trim(),
            maxLines: 3,
            maxLength: 500,
            decoration: const InputDecoration(hintText: 'Опишите причину'),
            validator: (value) => (value ?? '').trim().length < 3
                ? 'Укажите причину: минимум 3 символа'
                : null,
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.of(dialogContext).pop(true);
                }
              },
              child: const Text('Подтвердить')),
        ],
      ),
    );

    if (ok == true && ctx.mounted) {
      await run(reason);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(backendChangesProvider);
    final backend = ref.watch(backendProvider);
    final session = ref.watch(sessionControllerProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Заказ'), actions: [
        IconButton(
            tooltip: 'Обновить заказ',
            onPressed: () => _load(force: true),
            icon: const Icon(Icons.refresh))
      ]),
      body: FutureBuilder<Order>(
        future: _future,
        builder: (ctx, snap) {
          if (snap.connectionState != ConnectionState.done)
            return const AppLoader();
          if (snap.hasError)
            return AppErrorView(message: (snap.error as Problem).userMessage);
          final order = snap.data!;
          return SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Center(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Header(order: order),
                          const SizedBox(height: AppSpacing.l),
                          if (order.isFull)
                            _FullBody(
                                order: order,
                                chatBusy: _openingChat,
                                onOpenChat: () => _openChat(order))
                          else
                            _LimitedBody(order: order),
                          const SizedBox(height: AppSpacing.xl),
                          _DetailSection(
                              title: 'Действия',
                              icon: Icons.touch_app_outlined,
                              child: _ActionsBar(
                                order: order,
                                onTake: () => _handle(
                                    () => backend.takeOrder(order.id),
                                    successMessage: 'Заказ взят в работу'),
                                onAssign: () async {
                                  final id = await showModalBottomSheet<int>(
                                    context: context,
                                    isScrollControlled: true,
                                    builder: (_) => AssignSheet(order: order),
                                  );
                                  if (id != null) {
                                    _handle(
                                        () => backend.assignOrder(
                                            id: order.id, assigneeId: id),
                                        successMessage: 'Заказ назначен');
                                  }
                                },
                                onUnassign: () => _unassign(order.id),
                                onSubmit: () async {
                                  final ok =
                                      await Navigator.of(context).push<bool>(
                                    MaterialPageRoute(
                                        builder: (_) => SubmitReportScreen(
                                            orderId: order.id)),
                                  );
                                  if (ok == true) _load();
                                },
                                onApprove: () => _approve(order),
                                onReturn: () => _return(order.id, order),
                                onCancel: () => _reason(context,
                                    title: 'Отменить заказ', run: (r) async {
                                  await _handle(
                                      () => backend.cancelOrder(
                                          id: order.id, reason: r),
                                      successMessage: 'Заказ отменён');
                                }),
                                onEdit: () async {
                                  await Navigator.of(context).push<bool>(
                                      MaterialPageRoute(
                                          builder: (_) =>
                                              CreateOrderScreen(order: order)));
                                  if (mounted) _load();
                                },
                                onRequest: (kind) async {
                                  final result = await context.push<bool>(
                                    '${AppRoutes.requests}/new',
                                    extra: CreateRequestArgs(
                                        order: order, kind: kind),
                                  );
                                  if (result == true) _load();
                                },
                              )),
                          const SizedBox(height: AppSpacing.xl),
                          if (session.isAdmin &&
                              order.isFull &&
                              order.createdBy != null)
                            Text('Создал: ${order.createdBy!.fullName}',
                                style: Theme.of(context).textTheme.bodySmall),
                        ],
                      ))));
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.order});
  final Order order;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tone = switch (order.status) {
      OrderStatus.newOrder => BadgeTone.primary,
      OrderStatus.inProgress => BadgeTone.warning,
      OrderStatus.review => BadgeTone.neutral,
      OrderStatus.completed => BadgeTone.success,
      OrderStatus.cancelled => BadgeTone.danger,
    };
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side:
              BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
      child: Padding(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(orderDateAndNumber(order), style: text.labelLarge),
                  StatusBadge(
                      label: order.status.label, tone: tone, dense: true),
                  if (order.isExtra == true)
                    const StatusBadge(
                        label: 'Дополнительный',
                        tone: BadgeTone.warning,
                        dense: true),
                ]),
            const SizedBox(height: 16),
            Text(order.title, style: text.headlineSmall),
            if (!order.isFull) ...[
              const SizedBox(height: 12),
              Text('Район: ${order.district.name}', style: text.bodyMedium)
            ],
          ])),
    );
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection(
      {required this.title, required this.icon, required this.child});
  final String title;
  final IconData icon;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 16),
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant)),
        child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(icon,
                        size: 21, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(title,
                            style: Theme.of(context).textTheme.titleMedium))
                  ]),
                  const SizedBox(height: 16),
                  child,
                ])),
      );
}

class _LimitedBody extends StatelessWidget {
  const _LimitedBody({required this.order});
  final Order order;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.l),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadii.medium),
      ),
      child: Row(
        children: [
          const Icon(Icons.lock_outline, color: AppColors.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Полные данные, адрес и контакт клиента появятся после того, как вы возьмёте заказ.',
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: AppColors.primary),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullBody extends ConsumerWidget {
  const _FullBody(
      {required this.order, required this.chatBusy, required this.onOpenChat});
  final Order order;
  final bool chatBusy;
  final VoidCallback onOpenChat;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final admin = ref.watch(sessionControllerProvider).isAdmin;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _DetailSection(
          title: 'Клиент',
          icon: Icons.person_outline,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ListTile(
                contentPadding: EdgeInsets.zero,
                leading: ClientAvatar(
                    displayName: order.contact?.displayName ?? '',
                    avatarUrl: order.contact?.avatarUrl ?? ''),
                title: Text(order.contact?.displayName ?? '—',
                    style: text.titleMedium),
                subtitle: admin && order.contact?.primaryPhone != null
                    ? Text(order.contact!.primaryPhone!,
                        textDirection: TextDirection.ltr)
                    : null,
                onTap: admin && order.contact != null
                    ? () =>
                        context.push(AppRoutes.contactEdit(order.contact!.id))
                    : null),
            if (order.contact != null)
              OutlinedButton.icon(
                  onPressed: chatBusy ? null : onOpenChat,
                  icon: chatBusy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.chat_bubble_outline),
                  label: Text(order.conversationId == null
                      ? 'Написать клиенту'
                      : 'Открыть чат')),
          ])),
      _DetailSection(
          title: 'Что нужно сделать',
          icon: Icons.assignment_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                  (order.description ?? '').isEmpty
                      ? 'Дополнительного описания нет'
                      : order.description!,
                  style: text.bodyLarge),
              if (order.lengthMeters case final String meters) ...[
                const SizedBox(height: 8),
                Text('Метраж · ${meters.replaceAll('.', ',')} м',
                    style: text.bodyLarge),
              ],
            ],
          )),
      _DetailSection(
          title: 'Где выполнить',
          icon: Icons.location_on_outlined,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(order.district.name, style: text.labelLarge),
            const SizedBox(height: 8),
            SelectableText(order.address ?? '—', style: text.bodyLarge),
          ])),
      _DetailSection(
          title: 'Исполнитель',
          icon: Icons.engineering_outlined,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            MasterGroupBadge(group: order.workGroup),
            const SizedBox(height: 8),
            if (order.assignee != null)
              Row(children: [
                StaffAvatar(
                    name: order.assignee!.fullName,
                    photo: order.assignee!.photo,
                    radius: 22),
                const SizedBox(width: 10),
                Expanded(
                    child:
                        Text(order.assignee!.fullName, style: text.bodyLarge)),
              ])
            else
              Text('Ещё не назначен', style: text.bodyLarge),
          ])),
      _DetailSection(
          title: 'Фотографии',
          icon: Icons.photo_library_outlined,
          child: AttachmentsSection(
              orderId: order.id,
              canEdit: admin || order.status == OrderStatus.inProgress)),
      if (order.status == OrderStatus.review ||
          order.status == OrderStatus.completed)
        _DetailSection(
            title: 'Фотоотчёт',
            icon: Icons.fact_check_outlined,
            child: AttachmentsSection(
                orderId: order.id, canEdit: false, reportsOnly: true)),
      Card(
          margin: const EdgeInsets.only(bottom: 16),
          child: ExpansionTile(
            leading: Icon(Icons.payments_outlined,
                color: Theme.of(context).colorScheme.primary),
            title: const Text('Стоимость и оплата'),
            childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            children: [_FinanceSection(order: order)],
          )),
      if ((order.lastReturnReason ?? '').isNotEmpty)
        _DetailSection(
            title: 'Причина возврата',
            icon: Icons.undo,
            child: Text(order.lastReturnReason!, style: text.bodyLarge)),
    ]);
  }
}

class _FinanceSection extends StatelessWidget {
  const _FinanceSection({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final showAll = order.totalAmount != null; // admin
    final rows = <(String, int?)>[
      if (showAll) ('Стоимость заказа', order.totalAmount),
      if (order.finalAmount != null) ('Окончательная сумма', order.finalAmount),
      if (showAll) ('Аванс', order.advanceAmount),
      ('Сумма сотрудника', order.employeeAmount),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Финансы', style: text.labelLarge),
        const SizedBox(height: 6),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.l, vertical: AppSpacing.m),
            child: Column(
              children: [
                for (final r in rows) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(child: Text(r.$1, style: text.bodyMedium)),
                        Text(formatMoney(r.$2 ?? 0), style: text.titleMedium),
                      ],
                    ),
                  ),
                  if (r != rows.last) const Divider(height: 1),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ActionsBar extends StatelessWidget {
  const _ActionsBar({
    required this.order,
    required this.onTake,
    required this.onAssign,
    required this.onUnassign,
    required this.onSubmit,
    required this.onApprove,
    required this.onReturn,
    required this.onCancel,
    required this.onEdit,
    required this.onRequest,
  });
  final Order order;
  final VoidCallback onTake;
  final VoidCallback onAssign;
  final VoidCallback onUnassign;
  final VoidCallback onSubmit;
  final VoidCallback onApprove;
  final VoidCallback onReturn;
  final VoidCallback onCancel;
  final VoidCallback onEdit;
  final ValueChanged<RequestKind> onRequest;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final action in order.allowedActions) {
      switch (action) {
        case OrderAction.take:
          children.add(FilledButton.icon(
              onPressed: onTake,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Взять заказ')));
        case OrderAction.assign:
          children.add(OutlinedButton.icon(
              onPressed: onAssign,
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Назначить')));
        case OrderAction.unassign:
          children.add(OutlinedButton.icon(
              onPressed: onUnassign,
              icon: const Icon(Icons.person_remove_outlined),
              label: const Text('Снять с заказа')));
        case OrderAction.submit:
          children.add(FilledButton.icon(
              onPressed: onSubmit,
              icon: const Icon(Icons.check),
              label: const Text('Отправить на проверку')));
        case OrderAction.approve:
          children.add(FilledButton.icon(
              onPressed: onApprove,
              style: FilledButton.styleFrom(
                  backgroundColor: AppColors.success,
                  foregroundColor: Colors.white),
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Завершить заказ')));
        case OrderAction.returnOrder:
          children.add(OutlinedButton.icon(
              onPressed: onReturn,
              icon: const Icon(Icons.undo),
              label: Text(order.status == OrderStatus.completed
                  ? 'Вернуть назад'
                  : 'Вернуть')));
        case OrderAction.cancel:
          children.add(OutlinedButton.icon(
              onPressed: onCancel,
              icon: const Icon(Icons.close),
              label: const Text('Отменить')));
        case OrderAction.edit:
          children.add(OutlinedButton.icon(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Изменить')));
        case OrderAction.requestExtraOrder:
          children.add(FilledButton.icon(
              onPressed: () => onRequest(RequestKind.extraOrder),
              icon: const Icon(Icons.add),
              label: const Text('Запросить дополнительно')));
        case OrderAction.requestChange:
          children.add(OutlinedButton.icon(
              onPressed: () => onRequest(RequestKind.change),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Запросить изменение')));
        case OrderAction.requestCancel:
          children.add(OutlinedButton.icon(
              onPressed: () => onRequest(RequestKind.cancel),
              icon: const Icon(Icons.cancel_outlined),
              label: const Text('Запросить отмену')));
        case OrderAction.requestRelease:
          children.add(OutlinedButton.icon(
              onPressed: () => onRequest(RequestKind.release),
              icon: const Icon(Icons.exit_to_app),
              label: const Text('Снять меня с заказа')));
      }
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final child in children)
        Padding(padding: const EdgeInsets.only(bottom: 10), child: child)
    ]);
  }
}

class _ReturnDialog extends StatefulWidget {
  @override
  State<_ReturnDialog> createState() => _ReturnDialogState();
}

class _ApproveDialog extends StatefulWidget {
  const _ApproveDialog();

  @override
  State<_ApproveDialog> createState() => _ApproveDialogState();
}

class _ApproveDialogState extends State<_ApproveDialog> {
  final _amount = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    final value = parseMoney(_amount.text);
    if (value == null || value > 2147483647) {
      setState(() => _error = 'Укажите окончательную сумму в сомах');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Завершить заказ'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Укажите окончательную сумму, за которую завершён заказ.'),
          const SizedBox(height: AppSpacing.m),
          MoneyField(controller: _amount, label: 'Окончательная сумма'),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: AppColors.danger)),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Отмена')),
        FilledButton(onPressed: _submit, child: const Text('Завершить')),
      ],
    );
  }
}

class _ReturnDialogState extends State<_ReturnDialog> {
  final _reason = TextEditingController();
  bool _toPool = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Вернуть заказ'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
              controller: _reason,
              maxLines: 3,
              decoration: const InputDecoration(hintText: 'Причина возврата')),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            title: const Text('Вернуть в общий список'),
            subtitle:
                const Text('Заказ снова станет доступен всем сотрудникам'),
            value: _toPool,
            onChanged: (v) => setState(() => _toPool = v),
            contentPadding: EdgeInsets.zero,
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Отмена')),
        FilledButton(
          onPressed: () {
            if (_reason.text.trim().length < 3) return;
            Navigator.of(context)
                .pop((reason: _reason.text.trim(), toPool: _toPool));
          },
          child: const Text('Вернуть'),
        ),
      ],
    );
  }
}
