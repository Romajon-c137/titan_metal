import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/contacts/contact_edit_screen.dart';
import 'package:custom_messenger/features/orders/order_details_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

Order orderFixture(String status) => Order.fromJson({
      'id': 15,
      'number': 15,
      'status': status,
      'access': 'full',
      'title': 'Монтаж окон',
      'district': {'id': 1, 'name': 'Центр'},
      'version': 2,
      'created_at': '2026-10-07T08:00:00Z',
      'allowed_actions':
          status == 'completed' ? ['return'] : ['edit', 'approve', 'return'],
      'contact': {'id': 9, 'display_name': 'Клиент'},
      'description': 'Описание'
    });

class ContactOrdersBackend extends FakeBackend {
  int? requestedContact;
  bool reopened = false;
  @override
  Future<Contact> getContact(int id) async => Contact(
      id: id, displayName: 'Клиент', phones: [], createdAt: DateTime(2026));
  @override
  Future<List<Order>> listOrders(
      {Set<OrderStatus>? statuses,
      int? districtId,
      int? contactId,
      bool onlyMine = false}) async {
    requestedContact = contactId;
    return [orderFixture('completed')];
  }

  @override
  Future<Order> getOrder(int id) async =>
      orderFixture(reopened ? 'review' : 'completed');
  @override
  Future<Order> returnOrder(
      {required int id, required String reason, required bool toPool}) async {
    expect(id, 15);
    expect(reason, 'Исправить данные');
    expect(toPool, isFalse);
    reopened = true;
    return orderFixture('review');
  }
}

void main() {
  testWidgets('contact card loads linked orders without a status filter',
      (tester) async {
    final backend = ContactOrdersBackend();
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: ContactEditScreen(contactId: 9))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Заказы клиента'));
    expect(backend.requestedContact, 9);
    expect(find.text('№15 · Монтаж окон'), findsOneWidget);
    expect(find.text(OrderStatus.completed.label), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('completed order returns to review and exposes edit button',
      (tester) async {
    final backend = ContactOrdersBackend();
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: OrderDetailsScreen(orderId: 15))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Вернуть назад'));
    await tester.tap(find.text('Вернуть назад'));
    await tester.pumpAndSettle();
    expect(find.text('Вернуть на проверку'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Исправить данные');
    await tester.tap(find.text('Подтвердить'));
    await tester.pumpAndSettle();
    expect(backend.reopened, isTrue);
    expect(find.text('Изменить'), findsOneWidget);
    expect(find.text('Завершить заказ'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
