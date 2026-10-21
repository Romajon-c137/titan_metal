import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/chats/order_status_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cases = <OrderStatus?, Color?>{
    OrderStatus.newOrder: const Color(0xFF2196F3),
    OrderStatus.inProgress: const Color(0xFFFF9800),
    OrderStatus.completed: const Color(0xFF4CAF50),
    OrderStatus.review: const Color(0xFF00BFA5),
    OrderStatus.cancelled: null,
    null: null,
  };
  for (final entry in cases.entries) {
    testWidgets('avatar reflects ${entry.key} without changing layout',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Row(children: [
        OrderStatusAvatar(
            status: entry.key,
            radius: 27,
            backgroundColor: Colors.white,
            child: const Text('К')),
        const Text('Клиент'),
      ]))));
      final avatar = find.byType(OrderStatusAvatar);
      expect(tester.getSize(avatar), const Size(54, 54));
      final container = tester.widget<Container>(
          find.descendant(of: avatar, matching: find.byType(Container)).first);
      final border = (container.decoration! as BoxDecoration).border as Border?;
      expect(border?.top.color, entry.value);
      expect(find.text('Клиент'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
