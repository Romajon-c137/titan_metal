import 'dart:typed_data';

import 'package:custom_messenger/app/env.dart';
import 'package:custom_messenger/app/router.dart';
import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/contacts/contact_edit_screen.dart';
import 'package:custom_messenger/features/orders/create_order_screen.dart';
import 'package:custom_messenger/features/orders/orders_screen.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:custom_messenger/features/orders/order_details_screen.dart';
import 'package:custom_messenger/core/errors/problem.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

class _TestPicker extends ImagePicker {
  @override
  Future<List<XFile>> pickMultiImage(
          {double? maxWidth,
          double? maxHeight,
          int? imageQuality,
          int? limit,
          bool requestFullMetadata = true}) async =>
      [XFile('/test/photo.jpg')];
}

class _WorkflowBackend extends FakeBackend {
  int createdCount = 0, uploadAttempts = 0;
  ({MasterGroup workGroup, int districtId})? createdDefaults;
  Contact? offlineContact;
  @override
  Future<Contact> createContact(
      {required String displayName,
      required String phone,
      String note = '',
      bool createWhatsappChat = false}) async {
    offlineContact = Contact(
        id: 999,
        displayName: displayName,
        phones: [
          ContactPhone(e164: phone, isPrimary: true, hasWhatsappChat: false)
        ],
        createdAt: DateTime(2026));
    return offlineContact!;
  }

  late GoRouter router;
  @override
  Future<Order> createOrder(
      {required String title,
      required MasterGroup workGroup,
      required String description,
      required int districtId,
      required String address,
      required int contactId,
      int? conversationId,
      int totalAmount = 0,
      int advanceAmount = 0,
      int employeeAmount = 0,
      String? lengthMeters}) {
    createdCount++;
    createdDefaults = (workGroup: workGroup, districtId: districtId);
    return super.createOrder(
        title: title,
        workGroup: workGroup,
        description: description,
        districtId: districtId,
        address: address,
        contactId: contactId,
        conversationId: conversationId,
        totalAmount: totalAmount,
        advanceAmount: advanceAmount,
        employeeAmount: employeeAmount,
        lengthMeters: lengthMeters);
  }

  @override
  Future<OrderAttachment> uploadOrderAttachment(
      {required int orderId,
      required String filePath,
      Uint8List? bytes,
      String? fileName,
      String kind = 'photo'}) async {
    uploadAttempts++;
    if (uploadAttempts == 1)
      throw const Problem(code: 'network_error', status: 0, title: 'Failed');
    return OrderAttachment(
        id: 1,
        kind: kind,
        url: 'https://example.invalid/photo.jpg',
        thumbnailUrl: null,
        fileName: 'photo.jpg',
        createdAt: DateTime(2026),
        createdByName: 'Admin');
  }

  ChatMessage? location;
  @override
  Future<ChatMessage?> latestChatLocation(int conversationId) async => location;
  @override
  Future<List<Conversation>> conversations() async {
    final contact = await getContact(1);
    return [
      Conversation(
          id: 1,
          title: contact.displayName,
          phone: contact.primaryPhone!,
          lastMessagePreview: '',
          lastMessageAt: DateTime(2026, 10, 2),
          unreadCount: 0,
          contactId: contact.id)
    ];
  }
}

Future<void> _expandOrderDetails(WidgetTester tester) async {
  final details = find.text('Дополнительные данные');
  await tester.ensureVisible(details);
  await tester.tap(details);
  await tester.pumpAndSettle();
}

void main() {
  Future<_WorkflowBackend> open(WidgetTester tester,
      {ChatMessage? location}) async {
    final backend = _WorkflowBackend()..location = location;
    await tester.runAsync(() => backend.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    final container = ProviderContainer(overrides: [
      envProvider.overrideWithValue(const AppEnv.dev()),
      backendProvider.overrideWithValue(backend),
      orderPhotoPickerProvider.overrideWithValue(_TestPicker())
    ]);
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    backend.router = router;
    router.go(AppRoutes.chat(1));
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    return backend;
  }

  testWidgets('new offline client is selected without losing order draft',
      (tester) async {
    final backend = await open(tester);
    backend.router.go(AppRoutes.createOrder);
    await tester.pumpAndSettle();
    final title = find.byType(TextFormField).first;
    await tester.enterText(title, 'Заказ посетителя');
    tester.testTextInput.hide();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('order-client-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '+996990373761');
    tester.testTextInput.hide();
    await tester.pump();
    await tester.tap(find.text('Добавить нового клиента'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Посетитель');
    tester.testTextInput.hide();
    await tester.pump();
    await tester.tap(find.text('Сохранить контакт'));
    await tester.pumpAndSettle();
    expect(backend.offlineContact!.phones.single.hasWhatsappChat, isFalse);
    expect(find.text('Посетитель'), findsOneWidget);
    expect(find.text('Заказ посетителя'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('chat plus preselects client and keeps originating conversation',
      (tester) async {
    final backend = await open(tester);
    await tester.tap(find.byTooltip('Создать заказ'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final screen =
        tester.widget<CreateOrderScreen>(find.byType(CreateOrderScreen));
    expect(screen.args!.contact!.id, 1);
    expect(screen.args!.conversationId, 1);
    expect(find.byKey(const ValueKey('order-client-picker')), findsOneWidget);
    expect(find.text(screen.args!.contact!.displayName), findsOneWidget);
    expect(screen.args!.contact!.primaryPhone,
        (await backend.getContact(1)).primaryPhone);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final withPhoto in [false, true]) {
    testWidgets('creating order opens list, optional photo retry=$withPhoto',
        (tester) async {
      final backend = await open(tester);
      await tester.tap(find.byTooltip('Создать заказ'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(
          find.byKey(const ValueKey('order-work-group-field')), findsNothing);
      expect(find.byType(DropdownButtonFormField<int>), findsNothing);
      await tester.enterText(
          find.byType(TextFormField).first, 'Новый реальный заказ');
      tester.testTextInput.hide();
      await tester.pump();
      if (withPhoto) {
        await _expandOrderDetails(tester);
        final addPhoto = find.text('Добавить фото');
        await tester.ensureVisible(addPhoto);
        await tester.tap(addPhoto);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Выбрать из галереи'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Убрать фото'), findsOneWidget);
      }
      await tester.tap(find.text('Создать заказ'));
      await tester.pumpAndSettle();
      if (withPhoto) {
        expect(find.byType(CreateOrderScreen), findsOneWidget);
        expect(backend.createdCount, 1);
        await tester.tap(find.text('Повторить загрузку фото'));
        await tester.pumpAndSettle();
        expect(backend.uploadAttempts, 2);
      }
      expect(backend.createdCount, 1);
      expect(backend.createdDefaults,
          (workGroup: MasterGroup.primary, districtId: 1));
      expect(find.byType(OrdersScreen), findsOneWidget);
      expect(find.byType(CreateOrderScreen), findsNothing);
      expect(find.text('Заказ создан'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('admin edits order without creating a duplicate', (tester) async {
    final backend = await open(tester);
    backend.router.go(AppRoutes.orderDetails(1));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Изменить'));
    await tester.tap(find.text('Изменить'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Редактирование заказа'), findsOneWidget);
    await tester.enterText(
        find.byType(TextFormField).first, 'Изменённый заказ');
    await tester
        .ensureVisible(find.byKey(const ValueKey('order-address-field')));
    await tester.enterText(
        find.byKey(const ValueKey('order-address-field')), 'Новый адрес 25');
    tester.testTextInput.hide();
    await tester.pump();
    await tester.tap(find.text('Сохранить изменения'));
    await tester.pumpAndSettle();
    expect(find.byType(OrderDetailsScreen), findsOneWidget);
    expect(find.byType(CreateOrderScreen), findsNothing);
    final updated = await tester.runAsync(() => backend.getOrder(1));
    expect(updated!.title, 'Изменённый заказ');
    expect(updated.address, 'Новый адрес 25');
    expect(backend.createdCount, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('avatar opens contact and saved name is shown on return to chat',
      (tester) async {
    final backend = await open(tester);
    await tester.tap(find.byType(CircleAvatar).first);
    await tester.pumpAndSettle();
    expect(find.byType(ContactEditScreen), findsOneWidget);
    await tester.enterText(
        find.byType(TextFormField).first, 'Сохранённый клиент');
    await tester.tap(find.text('Сохранить контакт'));
    await tester.pumpAndSettle();
    expect((await backend.getContact(1)).displayName, 'Сохранённый клиент');
    expect(find.text('Сохранённый клиент'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('new order prefills customer location address', (tester) async {
    await open(tester,
        location: ChatMessage(
            id: 90,
            text: '',
            direction: 'in',
            createdAt: DateTime(2026, 10, 2),
            status: 'received',
            type: 'location',
            latitude: 40.5,
            longitude: 72.8,
            locationAddress: 'Ош, улица клиента, 10'));
    await tester.tap(find.byTooltip('Создать заказ'));
    await tester.pumpAndSettle();
    await _expandOrderDetails(tester);
    final address = tester.widget<TextFormField>(
        find.byKey(const ValueKey('order-address-field')));
    expect(address.initialValue, 'Ош, улица клиента, 10');
    await tester
        .ensureVisible(find.byKey(const ValueKey('order-address-field')));
    await tester.pumpAndSettle();
    expect(find.text('Последняя геопозиция из чата'), findsOneWidget);
    expect(find.byTooltip('Открыть на карте'), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('order-address-field')), 'Уточнённый адрес');
    await tester.pump();
    expect(
        tester
            .widget<TextFormField>(
                find.byKey(const ValueKey('order-address-field')))
            .controller!
            .text,
        'Уточнённый адрес');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('operator location cannot prefill customer address',
      (tester) async {
    await open(tester,
        location: ChatMessage(
            id: 91,
            text: '',
            direction: 'out',
            createdAt: DateTime(2026, 10, 2),
            status: 'sent',
            type: 'location',
            latitude: 0,
            longitude: 0));
    await tester.tap(find.byTooltip('Создать заказ'));
    await tester.pumpAndSettle();
    await _expandOrderDetails(tester);
    expect(
        tester
            .widget<TextFormField>(
                find.byKey(const ValueKey('order-address-field')))
            .controller!
            .text,
        isEmpty);
    expect(find.text('Последняя геопозиция из чата'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
