import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:custom_messenger/app/app.dart';
import 'package:custom_messenger/app/env.dart';
import 'package:custom_messenger/app/router.dart';
import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/data/http_backend.dart';
import 'package:custom_messenger/core/session/token_storage.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
      'real emulator sends text and microphone voice to approved number',
      (tester) async {
    final container = ProviderContainer(
        overrides: [envProvider.overrideWithValue(const AppEnv.dev())]);
    final backend = container.read(backendProvider) as HttpBackend;
    await backend.restoreSession();
    if (backend.currentMe == null) {
      const password = String.fromEnvironment('LIVE_TEST_PASSWORD');
      expect(password, isNotEmpty,
          reason: 'Provide authorized test account password');
      await backend.login(
          phone: '+996990373761',
          password: password,
          deviceId:
              await container.read(tokenStorageProvider).ensureDeviceId());
    }
    expect(backend.currentMe, isNotNull,
        reason: 'Log in once on emulator before running live test');
    final conversations = await backend.conversations();
    final target =
        conversations.singleWhere((chat) => chat.phone == '+996990373761');
    expect(target.connectionState, isNot('notAuthorized'));
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const CustomMessengerApp()));
    container.read(appRouterProvider).go('/chats/${target.id}');
    Future<void> waitUntil(bool Function() check, {int seconds = 30}) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (!check() && DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 300));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      expect(check(), isTrue, reason: 'Expected UI state did not appear');
    }

    await waitUntil(
        () => find.byTooltip('Записать голосовое').evaluate().isNotEmpty);
    final marker =
        'Проверка CRM с эмулятора ${DateTime.now().millisecondsSinceEpoch}';
    await tester.enterText(find.byType(TextField).first, marker);
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await waitUntil(
        () => find.byTooltip('Записать голосовое').evaluate().isNotEmpty);
    final text = (await backend.messagesFor(target.id))
        .singleWhere((message) => message.text == marker);
    expect(text.direction, 'out');
    await waitUntil(() => find.text(marker).evaluate().isNotEmpty);
    final started = DateTime.now().subtract(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Записать голосовое'));
    await waitUntil(
        () => find.byTooltip('Отправить голосовое').evaluate().isNotEmpty,
        seconds: 120);
    await tester.pump(const Duration(seconds: 3));
    await Future<void>.delayed(const Duration(seconds: 3));
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить голосовое'));
    await waitUntil(
        () => find.byTooltip('Записать голосовое').evaluate().isNotEmpty);
    final messages = await backend.messagesFor(target.id);
    final voice = messages.lastWhere((message) =>
        message.type == 'voice' && message.createdAt.isAfter(started));
    expect(voice.mediaUrl, isNotNull);
    await waitUntil(
        () => find.byTooltip('Слушать голосовое').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Слушать голосовое').last);
    await waitUntil(() => find.byTooltip('Пауза').evaluate().isNotEmpty,
        seconds: 15);
    await tester.tap(find.byTooltip('Пауза'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    print('LIVE_EMULATOR_VERIFIED text=${text.id} voice=${voice.id}');
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });
}
