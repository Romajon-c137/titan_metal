import 'package:flutter/material.dart';
import '../../core/models/models.dart';

Future<Contact?> pickContact(BuildContext context, List<Contact> contacts,
        {int? selectedId, Future<Contact?> Function(String query)? onCreate}) =>
    showModalBottomSheet<Contact>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 640),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      clipBehavior: Clip.antiAlias,
      builder: (_) => _ContactPicker(
          contacts: contacts, selectedId: selectedId, onCreate: onCreate),
    );

class ContactIdentity extends StatelessWidget {
  const ContactIdentity({super.key, required this.contact});
  final Contact contact;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = contact.displayName.trim();
    final phone = contact.primaryPhone ?? '';
    final onlyPhone = RegExp(r'^[+\d\s().-]+$').hasMatch(name) &&
        name.replaceAll(RegExp(r'\D'), '') ==
            phone.replaceAll(RegExp(r'\D'), '') &&
        phone.isNotEmpty;
    return Row(children: [
      CircleAvatar(
          backgroundColor: theme.colorScheme.primaryContainer,
          foregroundColor: theme.colorScheme.onPrimaryContainer,
          child: onlyPhone || name.isEmpty
              ? const Icon(Icons.person_outline)
              : Text(name.characters.first.toUpperCase())),
      const SizedBox(width: 12),
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(onlyPhone || name.isEmpty ? 'Клиент без имени' : name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall),
        if (phone.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(phone,
              textDirection: TextDirection.ltr,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ])),
    ]);
  }
}

class _ContactPicker extends StatefulWidget {
  const _ContactPicker(
      {required this.contacts, this.selectedId, this.onCreate});
  final Future<Contact?> Function(String query)? onCreate;
  final List<Contact> contacts;
  final int? selectedId;
  @override
  State<_ContactPicker> createState() => _ContactPickerState();
}

class _ContactPickerState extends State<_ContactPicker> {
  final _search = TextEditingController();
  String _query = '';
  bool _creating = false;
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final digits = query.replaceAll(RegExp(r'\D'), '');
    final list = widget.contacts
        .where((contact) =>
            query.isEmpty ||
            contact.displayName.toLowerCase().contains(query) ||
            (digits.isNotEmpty &&
                RegExp(r'^[+\d\s()-]+$').hasMatch(query) &&
                contact.phones.any((phone) =>
                    phone.e164.replaceAll(RegExp(r'\D'), '').contains(digits))))
        .toList()
      ..sort((a, b) =>
          a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    return FractionallySizedBox(
        heightFactor: .88,
        child: Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SafeArea(
              top: false,
              child: Column(children: [
                const SizedBox(height: 10),
                Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.outlineVariant,
                        borderRadius: BorderRadius.circular(2))),
                Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
                    child: Row(children: [
                      Expanded(
                          child: Text('Выбрать клиента',
                              style: Theme.of(context).textTheme.titleLarge)),
                      IconButton(
                          tooltip: 'Закрыть',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close)),
                    ])),
                Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    child: TextField(
                      controller: _search,
                      decoration: InputDecoration(
                          hintText: 'Имя или номер телефона',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Очистить поиск',
                                  onPressed: () {
                                    _search.clear();
                                    setState(() => _query = '');
                                  },
                                  icon: const Icon(Icons.close))),
                      onChanged: (value) => setState(() => _query = value),
                    )),
                if (widget.onCreate != null)
                  Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                      child: SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.person_add_alt_1),
                            label: Text(_creating
                                ? 'Создание…'
                                : 'Добавить нового клиента'),
                            onPressed: _creating
                                ? null
                                : () async {
                                    setState(() => _creating = true);
                                    try {
                                      final contact =
                                          await widget.onCreate!(_query.trim());
                                      if (mounted && contact != null)
                                        Navigator.pop(context, contact);
                                    } finally {
                                      if (mounted)
                                        setState(() => _creating = false);
                                    }
                                  },
                          ))),
                Expanded(
                    child: list.isEmpty
                        ? const Center(
                            child: Padding(
                                padding: EdgeInsets.all(24),
                                child: Text(
                                    'Клиенты не найдены. Попробуйте другое имя или номер.',
                                    textAlign: TextAlign.center)))
                        : ListView.separated(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                            itemCount: list.length,
                            separatorBuilder: (_, __) =>
                                const Divider(indent: 64, height: 1),
                            itemBuilder: (_, i) => ListTile(
                                key: ValueKey('contact-option-${list[i].id}'),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 8),
                                title: ContactIdentity(contact: list[i]),
                                trailing: list[i].id == widget.selectedId
                                    ? Icon(Icons.check_circle,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary)
                                    : const Icon(Icons.chevron_right, size: 20),
                                onTap: () => Navigator.pop(context, list[i])),
                          )),
              ])),
        ));
  }
}
