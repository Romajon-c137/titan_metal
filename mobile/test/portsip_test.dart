import 'package:custom_messenger/core/platform/portsip.dart';
import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/chats/chat_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

class CallFixture extends FakeBackend {
  int targetReads = 0;
  @override
  Future<String> chatCallTarget(int id) async { targetReads++; return '+996990373761'; }
  @override
  Future<List<Conversation>> conversations() async => [Conversation(id: 1, title: 'Клиент', lastMessagePreview: '', lastMessageAt: null, unreadCount: 0, contactId: null)];
  @override
  Future<List<ChatMessage>> messagesFor(int id) async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('iOS hides Android-only PortSIP action', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final backend = CallFixture();
    await tester.runAsync(() => backend.login(
        phone: '+996700000002',
        password: 'employee1',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: ChatScreen(conversationId: 1))));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Позвонить через PortSIP'), findsNothing);
    expect(backend.targetReads, 0);
    await expectLater(PortSip.dial('+996700000002'),
        throwsA(isA<PlatformException>()));
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
  for (final installed in [true, false]) {
    testWidgets('employee PortSIP button: installed=$installed, number fetched only on tap', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(PortSip.channel, (call) async {
        calls.add(call);
        return call.method == 'isInstalled' ? installed : null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(PortSip.channel, null));
      final backend = CallFixture();
      await tester.runAsync(() => backend.login(phone: '+996700000002', password: 'employee1', deviceId: 'demo-device'));
      await tester.pumpWidget(ProviderScope(overrides: [backendProvider.overrideWithValue(backend)], child: const MaterialApp(home: ChatScreen(conversationId: 1))));
      await tester.pumpAndSettle();
      expect(backend.targetReads, 0);
      expect(find.textContaining('996990373761'), findsNothing);
      await tester.tap(find.byTooltip('Позвонить через PortSIP'));
      await tester.pump(); await tester.pump(const Duration(milliseconds: 400));
      expect(backend.targetReads, installed ? 1 : 0);
      if (installed) {
        expect(calls.last.method, 'dial');
        expect(calls.last.arguments, {'phone': '+996990373761'});
        expect(find.textContaining('996990373761'), findsNothing);
      } else {
        expect(find.textContaining('Установите PortSIP Softphone'), findsOneWidget);
        expect(calls.where((call) => call.method == 'dial'), isEmpty);
      }
      await tester.pumpWidget(const SizedBox()); debugDefaultTargetPlatformOverride = null;
    });
  }
}
