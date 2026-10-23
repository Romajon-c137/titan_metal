import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/chats/chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

class CallFixture extends FakeBackend {
  CallFixture({this.callback = false});
  final bool callback;
  int targetReads = 0;
  int starts = 0;

  @override
  Future<ChatCallPlan> chatCallTarget(int id) async {
    targetReads++;
    return callback
        ? const ChatCallPlan(mode: 'pbx_callback', phone: '')
        : const ChatCallPlan(mode: 'zoiper', phone: '+996990373761');
  }

  @override
  Future<void> startChatCall(int id) async => starts++;

  @override
  Future<List<Conversation>> conversations() async => const [
        Conversation(
            id: 1,
            title: 'Клиент',
            lastMessagePreview: '',
            lastMessageAt: null,
            unreadCount: 0,
            contactId: null)
      ];

  @override
  Future<List<ChatMessage>> messagesFor(int id) async => [];
}

void main() {
  testWidgets('employee sees Zoiper call action in chat', (tester) async {
    final backend = CallFixture();
    await tester.runAsync(() => backend.login(
        phone: '+996700000002',
        password: 'employee1',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: ChatScreen(conversationId: 1))));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Позвонить через Zoiper'), findsOneWidget);
    expect(backend.targetReads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('employee extension starts masked PBX callback', (tester) async {
    final backend = CallFixture(callback: true);
    await tester.runAsync(() => backend.login(
        phone: '+996700000002',
        password: 'employee1',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: ChatScreen(conversationId: 1))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Позвонить через Zoiper'));
    await tester.pumpAndSettle();
    expect(backend.starts, 1);
    expect(find.textContaining('Zoiper сейчас позвонит'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
