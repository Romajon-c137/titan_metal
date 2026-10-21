import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/order_requests/request_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

class RejectBackend extends FakeBackend {
  String? savedReason;
  final request = OrderRequest(
      id: 44,
      kind: RequestKind.cancel,
      status: RequestStatus.pending,
      order: const OrderRef(
          id: 12, number: 1012, title: 'Заказ', status: OrderStatus.inProgress),
      author: const UserBrief(id: 7, fullName: 'Мастер'),
      comment: 'Причина',
      changes: null,
      resolvedBy: null,
      resolutionComment: '',
      resolvedAt: null,
      createdAt: DateTime(2026, 10, 7),
      allowedActions: const ['reject']);
  @override
  Future<OrderRequest> getRequest(int id) async => request;
  @override
  Future<OrderRequest> rejectRequest(int id, {required String reason}) async {
    savedReason = reason;
    return request;
  }
}

void main() {
  testWidgets('reject keeps nested screen, validates reason and persists once',
      (tester) async {
    final backend = RejectBackend();
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: MaterialApp(
            home: Navigator(
                initialRoute: '/request',
                onGenerateRoute: (settings) => MaterialPageRoute<void>(
                    settings: settings,
                    builder: (_) => settings.name == '/request'
                        ? const RequestDetailScreen(requestId: 44)
                        : const Scaffold(body: Text('BACK SCREEN')))))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отклонить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'x');
    await tester.tap(find.widgetWithText(FilledButton, 'Отклонить').last);
    await tester.pumpAndSettle();
    expect(find.text('Укажите причину: минимум 3 символа'), findsOneWidget);
    expect(backend.savedReason, isNull);
    await tester.enterText(
        find.byType(TextFormField), '  Проверенная причина  ');
    await tester.tap(find.widgetWithText(FilledButton, 'Отклонить').last);
    await tester.pumpAndSettle();
    expect(backend.savedReason, 'Проверенная причина');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(RequestDetailScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
