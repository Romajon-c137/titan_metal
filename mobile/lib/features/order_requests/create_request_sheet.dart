import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/problem.dart';
import '../../core/data/backend_provider.dart';
import '../../core/models/models.dart';
import '../../design_system/tokens.dart';

class CreateRequestArgs {
  const CreateRequestArgs({required this.order, required this.kind});
  final Order order;
  final RequestKind kind;
}

class CreateRequestForm extends ConsumerStatefulWidget {
  const CreateRequestForm(
      {super.key, required this.args, required this.onCreated});
  final CreateRequestArgs args;
  final VoidCallback onCreated;

  @override
  ConsumerState<CreateRequestForm> createState() => _CreateRequestFormState();
}

class _CreateRequestFormState extends ConsumerState<CreateRequestForm> {
  final _comment = TextEditingController();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _address = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final o = widget.args.order;
    if (widget.args.kind == RequestKind.change) {
      _title.text = o.title;
      _description.text = o.description ?? '';
      _address.text = o.address ?? '';
    }
  }

  Future<void> _submit() async {
    if (_comment.text.trim().length < 3) {
      setState(() => _error = 'Опишите причину (минимум 3 символа)');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      Map<String, dynamic>? changes;
      if (widget.args.kind == RequestKind.change) {
        changes = {};
        final o = widget.args.order;
        if (_title.text.trim() != o.title)
          changes['title'] = _title.text.trim();
        if (_description.text.trim() != (o.description ?? ''))
          changes['description'] = _description.text.trim();
        if (_address.text.trim() != (o.address ?? ''))
          changes['address'] = _address.text.trim();
        if (changes.isEmpty) {
          setState(() => _error = 'Внесите хотя бы одно изменение');
          return;
        }
      }
      await ref.read(backendProvider).createRequest(
            orderId: widget.args.order.id,
            kind: widget.args.kind,
            comment: _comment.text,
            changes: changes,
          );
      widget.onCreated();
    } on Problem catch (e) {
      setState(() => _error = e.userMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.args.kind;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(kind.label, style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 4),
          Text(
              'Заказ #${widget.args.order.number} · ${widget.args.order.title}',
              style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: AppSpacing.l),
          if (kind == RequestKind.change) ...[
            TextField(
                controller: _title,
                decoration: const InputDecoration(labelText: 'Название')),
            const SizedBox(height: AppSpacing.m),
            TextField(
                controller: _description,
                decoration: const InputDecoration(labelText: 'Описание'),
                maxLines: 3),
            const SizedBox(height: AppSpacing.m),
            TextField(
                controller: _address,
                decoration: const InputDecoration(labelText: 'Адрес')),
            const SizedBox(height: AppSpacing.m),
          ],
          TextField(
            controller: _comment,
            decoration: const InputDecoration(labelText: 'Комментарий'),
            maxLines: 3,
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.m),
            Text(_error!, style: const TextStyle(color: AppColors.danger)),
          ],
          const SizedBox(height: AppSpacing.l),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Отправить'),
          ),
        ],
      ),
    );
  }
}
