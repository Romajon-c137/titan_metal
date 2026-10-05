import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/router.dart';
import 'contact_create_screen.dart';

import '../../core/errors/problem.dart';
import '../../core/data/backend_provider.dart';
import '../../core/models/models.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/empty_state.dart';
import '../../design_system/widgets/loader.dart';

class ContactsScreen extends ConsumerStatefulWidget {
  const ContactsScreen({super.key});

  @override
  ConsumerState<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends ConsumerState<ContactsScreen> {
  final _search = TextEditingController();
  String _query = '';
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(backendChangesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Контакты')),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () async {
            final contact = await Navigator.of(context).push<Contact>(
                MaterialPageRoute(
                    builder: (_) =>
                        const ContactCreateScreen(returnContact: true)));
            if (!mounted || contact == null) return;
            setState(() {});
            if (contact.conversationId != null) {
              context.go(AppRoutes.chat(contact.conversationId!));
            }
          },
          icon: const Icon(Icons.person_add_alt),
          label: const Text('Добавить контакт')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Поиск по имени или номеру'),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Contact>>(
              future: ref.watch(backendProvider).contacts(query: _query),
              builder: (_, snap) {
                if (snap.connectionState != ConnectionState.done)
                  return const AppLoader();
                if (snap.hasError)
                  return AppErrorView(
                      message: (snap.error as Problem).userMessage);
                final list = snap.data ?? const [];
                if (list.isEmpty)
                  return const EmptyState(title: 'Контакты не найдены');
                return ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final c = list[i];
                    return ListTile(
                      onTap: () => context.push(AppRoutes.contactEdit(c.id)),
                      leading: CircleAvatar(
                        backgroundColor: AppColors.primarySoft,
                        child: Text(c.displayName.characters.first,
                            style: const TextStyle(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w700)),
                      ),
                      title: Text(c.displayName),
                      subtitle: Text(c.primaryPhone ?? ''),
                      trailing: c.conversationId != null
                          ? IconButton(
                              tooltip: 'Открыть чат',
                              onPressed: () =>
                                  context.go(AppRoutes.chat(c.conversationId!)),
                              icon: const Icon(Icons.chat_bubble_outline,
                                  color: AppColors.primary))
                          : null,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
