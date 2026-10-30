import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/data/http_backend.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/core/session/token_storage.dart';
import 'package:custom_messenger/design_system/theme.dart';
import 'package:custom_messenger/design_system/widgets/client_avatar.dart';
import 'package:custom_messenger/features/orders/orders_screen.dart';
import 'package:custom_messenger/features/orders/order_details_screen.dart';
import 'package:custom_messenger/features/orders/submit_report_screen.dart';
import 'package:custom_messenger/features/order_requests/requests_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

Order fixture({int? finalAmount}) => Order.fromJson({
      'id': 15,
      'number': 15,
      'status': 'review',
      'access': 'full',
      'title': 'Монтаж окон',
      'district': {'id': 1, 'name': 'Ош'},
      'version': 2,
      'created_at': '2026-10-02T08:00:00Z',
      'assignee': {'id': 2, 'full_name': 'Исполнитель'},
      'allowed_actions': ['approve', 'return'],
      'final_amount': finalAmount,
    });

Order fullOrderFixture() => Order.fromJson({
      'id': 16,
      'number': 1048,
      'status': 'in_progress',
      'access': 'full',
      'title': 'Монтаж окон',
      'district': {'id': 1, 'name': 'Ош'},
      'version': 2,
      'created_at': '2026-10-02T08:00:00Z',
      'contact': {
        'id': 7,
        'display_name': 'Алексей Миронов',
        'primary_phone': '+996555430820',
      },
      'assignee': {'id': 2, 'full_name': 'Исполнитель'},
      'allowed_actions': <String>[],
    });

class ReportBackend extends HttpBackend {
  ReportBackend()
      : super(dio: Dio(), tokens: TokenStorage(const FlutterSecureStorage()));
  bool submitted = false;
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
      {required int orderId, required List<int> reportIds}) async {
    submitted = true;
    return fixture();
  }
}

class ReviewBackend extends FakeBackend {
  int? approvedAmount;

  @override
  Future<Order> getOrder(int id) async => fixture();

  @override
  Future<List<Order>> listOrders(
          {Set<OrderStatus>? statuses,
          int? districtId,
          int? contactId,
          bool onlyMine = false}) async =>
      statuses?.contains(OrderStatus.review) == true ? [fixture()] : [];

  @override
  Future<Order> approveOrder(
      {required int id, required int finalAmount, String comment = ''}) async {
    approvedAmount = finalAmount;
    return fixture(finalAmount: finalAmount);
  }
}

class InProgressBackend extends FakeBackend {
  @override
  Future<List<Order>> listOrders(
          {Set<OrderStatus>? statuses,
          int? districtId,
          int? contactId,
          bool onlyMine = false}) async =>
      statuses?.contains(OrderStatus.inProgress) == true
          ? [fullOrderFixture()]
          : [];
}

void main() {
  testWidgets('order card shows assigned master', (tester) async {
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: OrderCard(order: fixture()))));
    expect(find.text('Мастер: Исполнитель'), findsOneWidget);
    expect(find.byIcon(Icons.engineering_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('order card uses compact title, number and client layout',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: OrderCard(order: fullOrderFixture()))));

    expect(find.text('Монтаж окон'), findsOneWidget);
    expect(find.text('#1048'), findsOneWidget);
    expect(find.textContaining('Заказ #'), findsNothing);
    expect(find.byType(ClientAvatar), findsNothing);

    final clientName = tester.widget<Text>(find.text('Алексей Миронов'));
    final clientPhone = tester.widget<Text>(find.text('+996555430820'));
    expect(
        clientName.style!.fontSize, greaterThan(clientPhone.style!.fontSize!));
    expect(tester.takeException(), isNull);
  });

  testWidgets('administrator can filter in-progress orders by master',
      (tester) async {
    final backend = InProgressBackend();
    await tester.runAsync(() => backend.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: OrdersScreen())));
    await tester.pumpAndSettle();

    await tester.tap(find.text('В работе'));
    await tester.pumpAndSettle();

    expect(find.text('Все мастера'), findsOneWidget);
    expect(find.text('Исполнитель'), findsOneWidget);
    await tester.tap(find.text('Исполнитель'));
    await tester.pumpAndSettle();
    expect(find.text('Мастер: Исполнитель'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('employee orders opens new orders by default', (tester) async {
    final backend = FakeBackend();
    await tester.runAsync(() => backend.login(
        phone: '+996700000002',
        password: 'employee1',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: OrdersScreen())));
    await tester.pumpAndSettle();
    expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 0);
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
    expect(find.textContaining('Окончательная сумма:'), findsNothing);
    expect(find.text('Проверить фотоотчёт и одобрить'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('employee submits existing photo report without final amount',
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
    expect(find.textContaining('Окончательная сумма'), findsNothing);
    await tester
        .ensureVisible(find.byWidgetPredicate((w) => w is FilledButton));
    await tester.tap(find.byWidgetPredicate((w) => w is FilledButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(backend.submitted, isTrue);
    expect(find.text('Открыть'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('administrator enters final amount when completing',
      (tester) async {
    final backend = ReviewBackend();
    await tester.runAsync(() => backend.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: MaterialApp(
            theme: buildLightTheme(),
            home: const OrderDetailsScreen(orderId: 15))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Завершить заказ'));
    await tester.tap(find.text('Завершить заказ'));
    await tester.pumpAndSettle();
    expect(find.text('Завершить заказ'), findsNWidgets(2));
    await tester.tap(find.widgetWithText(FilledButton, 'Завершить'));
    await tester.pump();
    expect(find.text('Укажите окончательную сумму в сомах'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '18500');
    await tester.tap(find.widgetWithText(FilledButton, 'Завершить'));
    await tester.pumpAndSettle();
    expect(backend.approvedAmount, 18500);
    expect(tester.takeException(), isNull);
  });
}
