import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../design_system/widgets/navigation_pill_item.dart';

class ChatSectionSwitcher extends StatelessWidget {
  const ChatSectionSwitcher(
      {super.key,
      required this.callsSelected,
      this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 4)});
  final bool callsSelected;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Padding(
        padding: padding,
        child: Container(
            height: 64,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                    color: dark
                        ? const Color(0xFF2F3644)
                        : const Color(0xFFE3E9F1)),
                boxShadow: [
                  BoxShadow(
                      color: (dark ? Colors.black : const Color(0xFF0F172A))
                          .withOpacity(dark ? 0.55 : 0.10),
                      blurRadius: 28,
                      spreadRadius: -2,
                      offset: const Offset(0, -4))
                ]),
            child: Row(children: [
              for (final calls in [false, true])
                Expanded(
                    child: NavigationPillItem(
                        icon: calls
                            ? Icons.phone_outlined
                            : Icons.chat_bubble_outline,
                        selectedIcon: calls ? Icons.phone : Icons.chat_bubble,
                        label: calls ? 'Звонки' : 'Чаты',
                        selected: calls == callsSelected,
                        radius: 20,
                        onTap: () {
                          if (calls != callsSelected)
                            context.go(calls ? '/calls' : '/chats');
                        }))
            ])));
  }
}
