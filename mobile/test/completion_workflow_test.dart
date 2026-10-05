import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/data/http_backend.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/core/session/token_storage.dart';
import 'package:custom_messenger/design_system/theme.dart';
import 'package:custom_messenger/features/orders/orders_screen.dart';
import 'package:custom_messenger/features/orders/submit_report_screen.dart';
import 'package:custom_messenger/features/order_requests/requests_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';
import 'package:custom_messenger/design_system/widgets/money_field.dart';

Order fixture() => Order.fromJson({
      'id': 15,
      'number': 15,
      'status': 'review',
      'access': 'full',
      'title': 'Монтаж окон',
      'district': {'id': 1, 'name': 'Ош'},
      'version': 2,
      'created_at': '2026-10-02T08:00:00Z',
      'assignee': {'id': 2, 'full_name': 'Исполнитель'},
      'final_amount': 12500,
    });

class ReportBackend extends HttpBackend {
  ReportBackend()
      : super(dio: Dio(), tokens: TokenStorage(const FlutterSecureStorage()));
  int? submittedAmount;
  bool photos = true;
  @override
  Future<Order> getOrder(int id) async => fixture();
  @override
  Future<List<OrderAttachment>> orderAttachments(int id,
          {String? kind}) async =>
      photos
          ? [
              OrderAttachment(
                  id: 1,
                  kind: 'report',
                  url: '',
                  thumbnailUrl: null,
                  fileName: 'report.jpg',
                  createdAt: DateTime(2026),
                  createdByName: 'Исполнитель'),
            ]
          : [];
  @override
  Future<Order> submitWithReport(
      {required int orderId,
      required List<int> reportIds,
      required int finalAmount,
      String comment = ''}) async {
    submittedAmount = finalAmount;
    return fixture();
  }
}

class ReviewBackend extends FakeBackend {
  @override
  Future<List<Order>> listOrders(
          {Set<OrderStatus>? statuses, int? districtId, bool onlyMine = false}) async =>
      statuses?.contains(OrderStatus.review) == true ? [fixture()] : [];
}

void main() {
  testWidgets('order card shows assigned master', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: OrderCard(order: fixture()))));
    expect(find.text('Мастер: Исполнитель'), findsOneWidget);
    expect(find.byIcon(Icons.engineering_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('employee orders opens in progress by default', (tester) async {
    final backend = FakeBackend();
    await tester.runAsync(() => backend.login(
        phone: '+996700000002',
        password: 'employee1',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: OrdersScreen())));
    await tester.pumpAndSettle();
    expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'requests includes completed work waiting for administrator approval',
      (tester) async {
    final backend = ReviewBackend();
    await tester.runAsync(() => backend.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: MaterialApp(
            theme: buildLightTheme(), home: const RequestsScreen())));
    await tester.pumpAndSettle();
    expect(find.byType(ReviewOrderCard), findsOneWidget);
    expect(find.text('Окончательная сумма: ${formatMoney(12500)}'), findsOneWidget);
    expect(find.text('Проверить фотоотчёт и одобрить'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'report requires final amount and submits existing photos on retry',
      (tester) async {
    final backend = ReportBackend();
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: MaterialApp(
            theme: buildLightTheme(),
            home: Builder(
                builder: (ctx) => Scaffold(
                    body: TextButton(
                        onPressed: () => Navigator.of(ctx).push(
                            MaterialPageRoute<bool>(
                                builder: (_) =>
                                    const SubmitReportScreen(orderId: 15))),
                        child: const Text('Открыть')))))));
    await tester.tap(find.text('Открыть'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final amount = find.byType(TextFormField);
    await tester.enterText(amount, '');
    tester.testTextInput.hide();
    await tester.pump();
    await tester.ensureVisible(
        find.byWidgetPredicate((w) => w is FilledButton));
    await tester
        .tap(find.byWidgetPredicate((w) => w is FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Укажите окончательную сумму в сомах'), findsOneWidget);
    expect(backend.submittedAmount, isNull);
    await tester.enterText(amount, '18000');
    tester.testTextInput.hide();
    await tester.ensureVisible(
        find.byWidgetPredicate((w) => w is FilledButton));
    await tester
        .tap(find.byWidgetPredicate((w) => w is FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(backend.submittedAmount, 18000);
    expect(find.text('Открыть'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
