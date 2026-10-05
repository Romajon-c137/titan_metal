import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class ChatSectionSwitcher extends StatelessWidget {
  const ChatSectionSwitcher({
    super.key,
    required this.callsSelected,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 4),
  });

  final bool callsSelected;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: padding,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: colors.onSurface.withOpacity(0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.outlineVariant.withOpacity(0.5)),
        ),
        child: Row(children: [
          for (final calls in [false, true])
            Expanded(
              child: TextButton.icon(
                onPressed: () {
                  if (calls != callsSelected) {
                    context.go(calls ? '/calls' : '/chats');
                  }
                },
                icon: Icon(
                    calls ? Icons.phone_outlined : Icons.chat_bubble_outline,
                    size: 18),
                label: Text(calls ? 'Звонки' : 'Чаты',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  foregroundColor: calls == callsSelected
                      ? colors.primary
                      : colors.onSurfaceVariant,
                  backgroundColor: calls == callsSelected
                      ? colors.primary.withOpacity(0.12)
                      : Colors.transparent,
                  textStyle: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: calls == callsSelected
                          ? FontWeight.w700
                          : FontWeight.w500),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
