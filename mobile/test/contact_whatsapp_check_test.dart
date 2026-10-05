import 'package:custom_messenger/core/data/backend.dart';
import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/contacts/contact_create_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_backend.dart';

class _UnavailableWhatsAppBackend extends FakeBackend {
  @override
  Future<WhatsAppCheckResult> checkWhatsApp(String phone) async =>
      WhatsAppCheckResult(
          phone: phone, availability: WhatsAppAvailability.unavailable);
}

class _ImmediateSaveBackend extends FakeBackend {
  bool? createWhatsappChat;

  @override
  Future<Contact> createContact(
      {required String displayName,
      required String phone,
      String note = '',
      bool createWhatsappChat = false}) async {
    this.createWhatsappChat = createWhatsappChat;
    return Contact(
        id: 91,
        displayName: displayName,
        phones: [
          ContactPhone(
              e164: phone, isPrimary: true, hasWhatsappChat: createWhatsappChat)
        ],
        createdAt: DateTime(2026),
        conversationId: createWhatsappChat ? 73 : null);
  }
}

void main() {
  testWidgets('shows a red warning for a number without WhatsApp',
      (tester) async {
    await tester.pumpWidget(ProviderScope(overrides: [
      backendProvider.overrideWithValue(_UnavailableWhatsAppBackend())
    ], child: const MaterialApp(home: ContactCreateScreen())));

    await tester.enterText(
        find.byType(TextFormField).at(1), '+996 555 123 456');
    await tester.pump(const Duration(milliseconds: 701));
    await tester.pump();

    final warning = find.text('WhatsApp по этому номеру не найден');
    expect(warning, findsOneWidget);
    final text = tester.widget<Text>(warning);
    expect(text.style?.color, isNotNull);
  });

  testWidgets('checks WhatsApp before an immediate contact save',
      (tester) async {
    final backend = _ImmediateSaveBackend();
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: ContactCreateScreen())));

    await tester.enterText(find.byType(TextFormField).at(0), 'Новый клиент');
    await tester.enterText(
        find.byType(TextFormField).at(1), '+996 555 123 456');
    await tester.tap(find.text('Сохранить контакт'));
    await tester.pumpAndSettle();

    expect(backend.createWhatsappChat, isTrue);
  });
}
