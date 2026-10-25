import 'dart:async';
import 'package:custom_messenger/core/data/backend_provider.dart';
import 'support/fake_backend.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/chats/chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _ChatFixture extends FakeBackend {
  bool failSend = false;
  Completer<void>? sendGate;
  final List<ChatMessage> newMessages = [];
  @override
  Future<List<Conversation>> conversations() async => [
        Conversation(
            id: 1,
            title: 'Тестовый чат',
            lastMessagePreview: 'Привет',
            lastMessageAt: DateTime(2026, 10, 1),
            unreadCount: 1,
            contactId: null)
      ];
  @override
  Future<List<ChatMessage>> messagesFor(int id) async => [
        ChatMessage(
            id: 1,
            text: 'Привет',
            direction: 'in',
            createdAt: DateTime(2026, 10, 1, 12),
            status: 'received'),
        ChatMessage(
            id: 2,
            text: 'Мой ответ',
            direction: 'out',
            createdAt: DateTime(2026, 10, 1, 12, 1),
            status: 'sent'),
        ...newMessages,
      ];
  @override
  Future<ChatMessage> sendMessage(
      {required int conversationId, required String text}) async {
    if (failSend) throw Exception('Нет соединения');
    if (sendGate != null) await sendGate!.future;
    return ChatMessage(
        id: 2,
        text: text,
        direction: 'out',
        createdAt: DateTime.now(),
        status: 'pending');
  }
}

void main() {
  Future<void> open(WidgetTester tester, _ChatFixture backend) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: ChatScreen(conversationId: 1))));
    await tester.pumpAndSettle();
  }

  testWidgets('calls and employee attribution are internal chat details',
      (tester) async {
    final backend = _ChatFixture();
    backend.newMessages.addAll([
      ChatMessage(
          id: 3,
          text: 'Пропущенный звонок',
          direction: 'in',
          type: 'call',
          callStatus: 'missed',
          createdAt: DateTime(2026, 10, 1, 12, 2),
          status: 'received'),
      ChatMessage(
          id: 4,
          text: 'Будем через час',
          direction: 'out',
          senderName: 'Мирлан',
          createdAt: DateTime(2026, 10, 1, 12, 3),
          status: 'sent'),
    ]);
    await open(tester, backend);
    expect(find.text('Пропущенный звонок'), findsOneWidget);
    expect(find.byIcon(Icons.phone_missed), findsOneWidget);
    expect(find.text('Отправил: Мирлан'), findsOneWidget);
    expect(find.text('Будем через час'), findsOneWidget);
    await tester.longPress(find.text('Пропущенный звонок'));
    await tester.pumpAndSettle();
    expect(find.text('Ответить'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('chat loads title, supports reply and fits phone',
      (tester) async {
    await open(tester, _ChatFixture());
    expect(find.text('Тестовый чат'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.longPress(find.text('Привет'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ответить'));
    await tester.pumpAndSettle();
    expect(find.text('Ответ на сообщение'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('swiping a message right starts a focused reply', (tester) async {
    await open(tester, _ChatFixture());
    await tester.drag(find.byKey(const ValueKey(1)), const Offset(80, 0));
    await tester.pumpAndSettle();

    expect(find.text('Ответ на сообщение'), findsOneWidget);
    expect(find.text('Привет'), findsNWidgets(2));
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('attachment actions form an aligned three by two grid',
      (tester) async {
    await open(tester, _ChatFixture());
    await tester.tap(find.byTooltip('Прикрепить'));
    await tester.pumpAndSettle();

    final camera = tester.getCenter(find.text('Камера'));
    final gallery = tester.getCenter(find.text('Галерея'));
    final file = tester.getCenter(find.text('Файл'));
    final location = tester.getCenter(find.text('Локация'));
    final contact = tester.getCenter(find.text('Контакт'));
    final poll = tester.getCenter(find.text('Опрос'));

    expect(camera.dy, closeTo(gallery.dy, 0.1));
    expect(camera.dy, closeTo(file.dy, 0.1));
    expect(location.dy, closeTo(contact.dy, 0.1));
    expect(location.dy, closeTo(poll.dy, 0.1));
    expect(camera.dx, closeTo(location.dx, 0.1));
    expect(gallery.dx, closeTo(contact.dx, 0.1));
    expect(file.dx, closeTo(poll.dx, 0.1));
    expect(camera.dy, lessThan(location.dy));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('failed send retains draft and reports failure', (tester) async {
    await open(tester, _ChatFixture()..failSend = true);
    await tester.enterText(find.byType(TextField), 'Не терять черновик');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();
    expect(find.text('Не терять черновик'), findsOneWidget);
    expect(find.textContaining('Сообщение не отправлено'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('incoming is on left and outgoing is on right', (tester) async {
    await open(tester, _ChatFixture());
    final incoming = tester.widgetList<Align>(
        find.ancestor(of: find.text('Привет'), matching: find.byType(Align)));
    final outgoing = tester.widgetList<Align>(find.ancestor(
        of: find.text('Мой ответ'), matching: find.byType(Align)));
    expect(incoming.any((widget) => widget.alignment == Alignment.centerLeft),
        isTrue);
    expect(outgoing.any((widget) => widget.alignment == Alignment.centerRight),
        isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pending uses one check and sending uses two checks',
      (tester) async {
    final backend = _ChatFixture();
    backend.newMessages.addAll([
      ChatMessage(
          id: 3,
          text: 'В очереди',
          direction: 'out',
          createdAt: DateTime(2026, 10, 1, 12, 2),
          status: 'pending'),
      ChatMessage(
          id: 4,
          text: 'Передано провайдеру',
          direction: 'out',
          createdAt: DateTime(2026, 10, 1, 12, 3),
          status: 'sending'),
    ]);
    await open(tester, backend);

    expect(
        find.descendant(
            of: find.byKey(const ValueKey(3)),
            matching: find.byIcon(Icons.done)),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey(4)),
            matching: find.byIcon(Icons.done_all)),
        findsOneWidget);
    expect(find.byIcon(Icons.access_time), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('typing a new draft while sending does not erase it',
      (tester) async {
    final backend = _ChatFixture()..sendGate = Completer<void>();
    await open(tester, backend);
    await tester.enterText(find.byType(TextField), 'Первое сообщение');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    expect(find.byIcon(Icons.send), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.enterText(find.byType(TextField), 'Новый черновик');
    backend.sendGate!.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Новый черновик');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('new incoming message appears without reopening chat',
      (tester) async {
    final backend = _ChatFixture();
    await open(tester, backend);
    backend.newMessages.add(ChatMessage(
        id: 3,
        text: 'Новое входящее',
        direction: 'in',
        createdAt: DateTime(2026, 10, 1, 12, 2),
        status: 'received'));
    await tester.pump(const Duration(seconds: 45));
    await tester.pumpAndSettle();
    expect(find.text('Новое входящее'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
