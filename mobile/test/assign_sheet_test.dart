import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/errors/problem.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/orders/assign_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_backend.dart';

class AssignmentBackend extends FakeBackend {
  @override
  Future<List<Employee>> employees(
          {String? query, MasterGroup? workGroup}) async =>
      const [
        Employee(
          id: 2,
          fullName: 'Свободный мастер',
          phone: '+996700000002',
          activeOrderIds: [],
        ),
        Employee(
          id: 3,
          fullName: 'Занятый мастер',
          phone: '+996700000003',
          activeOrderIds: [42],
        ),
      ];
}

Order orderFixture() => Order.fromJson({
      'id': 15,
      'number': 1015,
      'status': 'in_progress',
      'access': 'full',
      'title': 'Монтаж окон',
      'district': {'id': 1, 'name': 'Ош'},
      'version': 2,
      'created_at': '2026-10-30T08:00:00Z',
      'allowed_actions': ['assign'],
    });

void main() {
  testWidgets('busy master cannot be selected', (tester) async {
    final backend = AssignmentBackend();
    await tester.pumpWidget(ProviderScope(
      overrides: [backendProvider.overrideWithValue(backend)],
      child: MaterialApp(
        home: Scaffold(body: AssignSheet(order: orderFixture())),
      ),
    ));
    await tester.pumpAndSettle();

    final freeTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'Свободный мастер'),
    );
    final busyTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'Занятый мастер'),
    );

    expect(freeTile.onTap, isNotNull);
    expect(busyTile.onTap, isNull);
    expect(find.text('1 заказ в работе'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('validation problem exposes its specific field message', () {
    final problem = Problem.fromJson({
      'code': 'validation_error',
      'status': 422,
      'title': 'Проверьте поля формы',
      'errors': {
        'assignee_id': [
          {
            'code': 'same_assignee',
            'message': 'Этот сотрудник уже исполнитель',
          }
        ],
      },
    });

    expect(problem.userMessage, 'Этот сотрудник уже исполнитель');
  });
}
