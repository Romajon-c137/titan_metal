import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/data/http_backend.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/core/session/token_storage.dart';
import 'package:custom_messenger/design_system/theme.dart';
import 'package:custom_messenger/design_system/widgets/client_avatar.dart';
import 'package:custom_messenger/design_system/widgets/staff_avatar.dart';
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

Order fullOrderFixture({List<String> allowedActions = const []}) =>
    Order.fromJson({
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
      'allowed_actions': allowedActions,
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
  int? unassignedOrderId;

  @override
  Future<Order> getOrder(int id) async =>
      fullOrderFixture(allowedActions: ['unassign']);

  @override
  Future<Order> unassignOrder({required int id, String reason = ''}) async {
    expect(reason, isEmpty);
    unassignedOrderId = id;
    return fullOrderFixture();
  }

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

class CompletedSearchBackend extends FakeBackend {
  String? receivedQuery;

  @override
  Future<List<Order>> searchCompletedOrders(String query) async {
    receivedQuery = query;
    return [
      Order.fromJson({
        'id': 99,
        'number': 1099,
        'status': 'completed',
        'access': 'full',
        'title': 'Монтаж крыши',
        'description': 'Работы полностью завершены',
        'district': {'id': 1, 'name': 'Ош'},
        'version': 3,
        'created_at': '2026-10-02T08:00:00Z',
        'completed_at': '2026-10-03T08:00:00Z',
        'assignee': {'id': 2, 'full_name': 'Исполнитель'},
        'created_by': {'id': 1, 'full_name': 'Администратор'},
        'allowed_actions': <String>[],
        'final_amount': 12500,
      })
    ];
  }
}

class NewOrdersBottomBackend extends FakeBackend {
  Order _order(int id, String title, String createdAt) => Order.fromJson({
        'id': id,
        'number': 1100 + id,
        'status': 'new',
        'access': 'full',
        'title': title,
        'district': {'id': 1, 'name': 'Ош'},
        'version': 1,
        'created_at': createdAt,
        'allowed_actions': <String>[],
      });

  @override
  Future<List<Order>> listOrders(
          {Set<OrderStatus>? statuses,
          int? districtId,
          int? contactId,
          bool onlyMine = false}) async =>
      statuses?.contains(OrderStatus.newOrder) == true
          ? [
              _order(2, 'Самый новый заказ', '2026-11-22T10:00:00Z'),
              _order(1, 'Старый заказ', '2026-11-22T08:00:00Z'),
            ]
          : [];
}

void main() {
  testWidgets('administrator confirms unassignment without a reason',
      (tester) async {
    final backend = InProgressBackend();
    await tester.pumpWidget(ProviderScope(
      overrides: [backendProvider.overrideWithValue(backend)],
      child: const MaterialApp(home: OrderDetailsScreen(orderId: 16)),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Снять с заказа'));
    await tester.tap(find.text('Снять с заказа'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Снять'));
    await tester.pumpAndSettle();
    expect(backend.unassignedOrderId, 16);
  });

  testWidgets('order card shows assigned master', (tester) async {
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: OrderCard(order: fixture()))));
    expect(
      find.descendant(
          of: find.byType(OrderCard), matching: find.text('Исполнитель')),
      findsOneWidget,
    );
    expect(find.byType(StaffAvatar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('order card uses compact title, number and client layout',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: OrderCard(order: fullOrderFixture()))));

    expect(find.text('Монтаж окон'), findsOneWidget);
    expect(find.text('02.10 | 1048#'), findsOneWidget);
    expect(find.textContaining('Создан'), findsNothing);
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
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    await tester.tap(find.text('В работе'));
    await tester.pumpAndSettle();

    expect(find.text('Все мастера'), findsOneWidget);
    final masterFilter = find.widgetWithText(ChoiceChip, 'Исполнитель');
    expect(masterFilter, findsOneWidget);
    await tester.tap(masterFilter);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
          of: find.byType(OrderCard), matching: find.text('Исполнитель')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('completed search uses backend and highlights matching card data',
      (tester) async {
    final backend = CompletedSearchBackend();
    await tester.runAsync(() => backend.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: OrdersScreen())));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Завершён'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '12500');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(backend.receivedQuery, '12500');
    expect(find.text('Итоговая сумма: 12500 сом'), findsOneWidget);
    final highlighted = tester.widget<RichText>(
        find.text('Итоговая сумма: 12500 сом', findRichText: true));
    expect(highlighted.text.toPlainText(), contains('12500'));
    bool hasYellowHighlight(InlineSpan span) {
      if (span is! TextSpan) return false;
      if (span.style?.backgroundColor == Colors.yellow) return true;
      return (span.children ?? const <InlineSpan>[]).any(hasYellowHighlight);
    }

    expect(hasYellowHighlight(highlighted.text), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new orders place the newest card at the bottom', (tester) async {
    final backend = NewOrdersBottomBackend();
    await tester.runAsync(() => backend.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: OrdersScreen())));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.text('Старый заказ')).dy,
        lessThan(tester.getTopLeft(find.text('Самый новый заказ')).dy));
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
