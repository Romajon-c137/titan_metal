import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/order_requests/request_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_backend.dart';

class _CancelRequestBackend extends FakeBackend {
  String? approvedAction;

  final request = OrderRequest(
    id: 44,
    kind: RequestKind.cancel,
    status: RequestStatus.pending,
    order: const OrderRef(
        id: 12,
        number: 1012,
        title: 'Монтаж двери',
        status: OrderStatus.inProgress),
    author: const UserBrief(id: 7, fullName: 'Мастер'),
    comment: 'Клиент отказался',
    changes: null,
    resolvedBy: null,
    resolutionComment: '',
    resolvedAt: null,
    createdAt: DateTime(2026, 10, 6),
    allowedActions: const ['approve', 'reject'],
  );

  @override
  Future<OrderRequest> getRequest(int id) async => request;

  @override
  Future<OrderRequest> approveRequest(int id,
      {String comment = '', String? cancelAction}) async {
    approvedAction = cancelAction;
    return request;
  }
}

void main() {
  testWidgets('admin must choose how to resolve a cancellation request',
      (tester) async {
    final backend = _CancelRequestBackend();
    await tester.pumpWidget(ProviderScope(
      overrides: [backendProvider.overrideWithValue(backend)],
      child: const MaterialApp(home: RequestDetailScreen(requestId: 44)),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Одобрить'));
    await tester.pumpAndSettle();

    expect(find.text('Что сделать с заказом?'), findsOneWidget);
    expect(find.text('Удалить заказ'), findsOneWidget);
    expect(find.text('Вернуть в новые'), findsOneWidget);

    await tester.tap(find.text('Вернуть в новые'));
    await tester.pumpAndSettle();
    expect(backend.approvedAction, 'move_to_new');
  });
}
