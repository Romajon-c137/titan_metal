import 'package:custom_messenger/core/data/backend_provider.dart';
import 'support/fake_backend.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/chats/chats_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _ChatsFixtureBackend extends FakeBackend {
  @override
  Future<List<Conversation>> conversations() async => [
        Conversation(
          id: 1,
          title: 'Тестовый диалог',
          lastMessagePreview: '[call]',
          lastMessageAt: DateTime(2026, 10, 1, 12),
          unreadCount: 12,
          contactId: null,
        ),
      ];
}

void main() {
  testWidgets('loaded chat with unread badge fits a phone screen',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [backendProvider.overrideWithValue(_ChatsFixtureBackend())],
      child: const MaterialApp(home: ChatsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Тестовый диалог'), findsOneWidget);
    expect(find.text('Пропущенный звонок'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byTooltip('Поиск'));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.enterText(find.byType(TextField), 'нет совпадений');
    await tester.pump();
    expect(find.text('Нет чатов'), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть поиск'));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Тестовый диалог'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
