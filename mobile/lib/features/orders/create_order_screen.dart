import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors/problem.dart';
import '../../core/fake/fake_backend.dart';
import '../../core/models/models.dart';
import '../../design_system/tokens.dart';

class CreateOrderScreen extends ConsumerStatefulWidget {
  const CreateOrderScreen({super.key});

  @override
  ConsumerState<CreateOrderScreen> createState() => _CreateOrderScreenState();
}

class _CreateOrderScreenState extends ConsumerState<CreateOrderScreen> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _address = TextEditingController();
  int? _districtId;
  int? _contactId;
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate() || _districtId == null || _contactId == null) {
      setState(() => _error = 'Заполните все поля');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(fakeBackendProvider).createOrder(
            title: _title.text,
            description: _description.text,
            districtId: _districtId!,
            address: _address.text,
            contactId: _contactId!,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Заказ создан')));
    } on Problem catch (e) {
      setState(() => _error = e.userMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final backend = ref.watch(fakeBackendProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Новый заказ')),
      body: FutureBuilder<List<District>>(
        future: backend.districts(),
        builder: (_, dSnap) {
          return FutureBuilder<List<Contact>>(
            future: backend.contacts(),
            builder: (_, cSnap) {
              final districts = dSnap.data ?? const [];
              final contacts = cSnap.data ?? const [];
              return SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.l),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: _title,
                        decoration: const InputDecoration(labelText: 'Название заказа'),
                        validator: (v) => (v ?? '').trim().length < 3 ? 'Минимум 3 символа' : null,
                      ),
                      const SizedBox(height: AppSpacing.m),
                      TextFormField(
                        controller: _description,
                        maxLines: 3,
                        decoration: const InputDecoration(labelText: 'Описание'),
                      ),
                      const SizedBox(height: AppSpacing.m),
                      DropdownButtonFormField<int>(
                        value: _districtId,
                        items: districts.map((d) => DropdownMenuItem(value: d.id, child: Text(d.name))).toList(),
                        onChanged: (v) => setState(() => _districtId = v),
                        decoration: const InputDecoration(labelText: 'Район'),
                      ),
                      const SizedBox(height: AppSpacing.m),
                      TextFormField(
                        controller: _address,
                        decoration: const InputDecoration(labelText: 'Адрес'),
                        validator: (v) => (v ?? '').trim().length < 3 ? 'Введите адрес' : null,
                      ),
                      const SizedBox(height: AppSpacing.m),
                      DropdownButtonFormField<int>(
                        value: _contactId,
                        items: contacts
                            .map((c) => DropdownMenuItem(
                                  value: c.id,
                                  child: Text('${c.displayName} · ${c.primaryPhone ?? ''}'),
                                ))
                            .toList(),
                        onChanged: (v) => setState(() => _contactId = v),
                        decoration: const InputDecoration(labelText: 'Клиент'),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: AppSpacing.m),
                        Text(_error!, style: const TextStyle(color: AppColors.danger)),
                      ],
                      const SizedBox(height: AppSpacing.l),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy
                            ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Text('Создать заказ'),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
