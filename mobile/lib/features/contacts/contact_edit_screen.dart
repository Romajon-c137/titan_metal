import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../app/router.dart';
import '../../core/data/backend_provider.dart';
import '../../core/models/models.dart';
import '../../design_system/widgets/photo_viewer.dart';

class ContactEditScreen extends ConsumerStatefulWidget {
  const ContactEditScreen({super.key, required this.contactId});
  final int contactId;
  @override
  ConsumerState<ContactEditScreen> createState() => _ContactEditScreenState();
}

class _ContactEditScreenState extends ConsumerState<ContactEditScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _note = TextEditingController();
  late Future<Contact> _future;
  late Future<List<Order>> _orders;
  Contact? _loaded;
  bool _saving = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _future = ref.read(backendProvider).getContact(widget.contactId);
    _orders = ref.read(backendProvider).listOrders(contactId: widget.contactId);
  }

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(backendProvider).saveContact(
          id: widget.contactId,
          displayName: _name.text.trim(),
          note: _note.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted)
        setState(
            () => _error = 'Не удалось сохранить контакт. Попробуйте ещё раз.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Контакт клиента')),
        body: FutureBuilder<Contact>(
            future: _future,
            builder: (_, snap) {
              if (snap.hasError)
                return Center(
                    child: TextButton(
                        onPressed: () => setState(_load),
                        child: const Text(
                            'Не удалось загрузить контакт. Повторить')));
              if (!snap.hasData)
                return const Center(child: CircularProgressIndicator());
              final contact = snap.data!;
              if (_loaded == null) {
                _loaded = contact;
                _name.text = contact.displayName;
                _note.text = contact.note;
              }
              return SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Form(
                      key: _form,
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(64),
                                onTap: contact.avatarUrl.isEmpty
                                    ? null
                                    : () => PhotoViewer.open(
                                        context, [contact.avatarUrl]),
                                child: Stack(
                                  children: [
                                    CircleAvatar(
                                      radius: 58,
                                      backgroundColor: const Color(0xffe0effe),
                                      backgroundImage:
                                          contact.avatarUrl.isNotEmpty
                                              ? CachedNetworkImageProvider(
                                                  contact.avatarUrl)
                                              : null,
                                      child: contact.avatarUrl.isEmpty
                                          ? const Icon(Icons.person,
                                              size: 64,
                                              color: Color(0xff1d75dd))
                                          : null,
                                    ),
                                    if (contact.avatarUrl.isNotEmpty)
                                      Positioned(
                                        right: 2,
                                        bottom: 2,
                                        child: Container(
                                          padding: const EdgeInsets.all(7),
                                          decoration: const BoxDecoration(
                                            color: Color(0xff1d75dd),
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(Icons.zoom_in,
                                              size: 18, color: Colors.white),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            TextFormField(
                                controller: _name,
                                textCapitalization: TextCapitalization.words,
                                maxLength: 120,
                                decoration: const InputDecoration(
                                    labelText: 'Имя клиента'),
                                validator: (value) =>
                                    (value ?? '').trim().isEmpty
                                        ? 'Введите имя клиента'
                                        : null),
                            const SizedBox(height: 12),
                            TextFormField(
                                initialValue: contact.primaryPhone ?? '',
                                readOnly: true,
                                decoration: const InputDecoration(
                                    labelText: 'Номер WhatsApp',
                                    prefixIcon: Icon(Icons.phone_outlined))),
                            const SizedBox(height: 16),
                            TextFormField(
                                controller: _note,
                                maxLines: 4,
                                maxLength: 2000,
                                decoration: const InputDecoration(
                                    labelText: 'Заметка о клиенте')),
                            if (_error != null)
                              Text(_error!,
                                  style: TextStyle(
                                      color:
                                          Theme.of(context).colorScheme.error)),
                            const SizedBox(height: 16),
                            FilledButton(
                                onPressed: _saving ? null : _save,
                                child: Text(_saving
                                    ? 'Сохранение…'
                                    : 'Сохранить контакт')),
                            const SizedBox(height: 24),
                            Text('Заказы клиента',
                                style: Theme.of(context).textTheme.titleMedium),
                            FutureBuilder<List<Order>>(
                              future: _orders,
                              builder: (context, snapshot) {
                                if (snapshot.hasError) {
                                  return TextButton(
                                      onPressed: () => setState(() {
                                            _orders = ref
                                                .read(backendProvider)
                                                .listOrders(
                                                    contactId:
                                                        widget.contactId);
                                          }),
                                      child: const Text(
                                          'Не удалось загрузить заказы. Повторить'));
                                }
                                if (!snapshot.hasData)
                                  return const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Center(
                                          child: CircularProgressIndicator()));
                                final orders = snapshot.data!;
                                if (orders.isEmpty)
                                  return const Padding(
                                      padding:
                                          EdgeInsets.symmetric(vertical: 16),
                                      child: Text(
                                          'У этого клиента пока нет заказов'));
                                return Column(children: [
                                  for (final order in orders)
                                    ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        leading: const Icon(
                                            Icons.format_list_bulleted_rounded),
                                        title: Text(
                                            '№${order.number} · ${order.title}'),
                                        subtitle: Text(order.status.label),
                                        trailing:
                                            const Icon(Icons.chevron_right),
                                        onTap: () async {
                                          await context.push(
                                              AppRoutes.orderDetails(order.id));
                                          if (!mounted) return;
                                          setState(() => _orders = ref
                                              .read(backendProvider)
                                              .listOrders(
                                                  contactId: widget.contactId));
                                        }),
                                ]);
                              },
                            ),
                          ])));
            }),
      );
}
