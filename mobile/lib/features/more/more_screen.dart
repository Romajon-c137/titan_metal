import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/session/session_controller.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/staff_avatar.dart';

class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);
    final me = session.me;
    return Scaffold(
      appBar: AppBar(toolbarHeight: 0, automaticallyImplyLeading: false),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.l),
        children: [
          _ProfileCard(
              name: me?.fullName ?? '',
              phone: me?.phone ?? '',
              role: session.isAdmin ? 'Администратор' : 'Сотрудник',
              photo: me?.photo ?? ''),
          const SizedBox(height: AppSpacing.m),
          if (session.isAdmin)
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: const Text('ИИ-помощник'),
              subtitle: const Text('Отчёт по завершённым заказам'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AppRoutes.assistant),
            ),
          if (session.isAdmin)
            ListTile(
              leading: const Icon(Icons.admin_panel_settings_outlined),
              title: const Text('Администрирование'),
              subtitle: const Text('Компания, сотрудники и доступы'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AppRoutes.administration),
            ),
          if (session.isAdmin)
            ListTile(
              leading: const Icon(Icons.people_outline),
              title: const Text('Контакты'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('${AppRoutes.more}/contacts'),
            ),
          ListTile(
            leading: const Icon(Icons.mark_email_unread_outlined),
            title: const Text('Запросы'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.requests),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('О приложении'),
            subtitle: const Text('Titan Metal v1.1.1'),
            onTap: () => showAboutDialog(
                context: context,
                applicationName: 'Titan Metal',
                applicationVersion: '1.1.1',
                children: const [
                  Text('CRM компании: клиенты, звонки, WhatsApp и заказы.')
                ]),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.logout, color: AppColors.danger),
            title:
                const Text('Выйти', style: TextStyle(color: AppColors.danger)),
            onTap: () => ref.read(sessionControllerProvider.notifier).signOut(),
          ),
        ],
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard(
      {required this.name,
      required this.phone,
      required this.role,
      required this.photo});
  final String name;
  final String phone;
  final String role;
  final String photo;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.l),
          child: Row(
            children: [
              StaffAvatar(name: name, photo: photo, radius: 26),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: Theme.of(context).textTheme.titleLarge),
                    Text('$phone · $role',
                        style: Theme.of(context).textTheme.bodyMedium),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
