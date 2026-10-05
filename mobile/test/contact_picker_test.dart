import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/contacts/contact_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Contact contact(int id, String name, String phone) => Contact(
        id: id,
        displayName: name,
        createdAt: DateTime(2026, 10, 2),
        phones: [
          ContactPhone(e164: phone, isPrimary: true, hasWhatsappChat: true)
        ]);

void main() {
  testWidgets('formatted phone search selects client with keyboard visible',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final target = contact(99, 'عميل 😎 +996990373761', '+996990373761');
    final contacts = [
      for (var i = 1; i < 70; i++)
        contact(i, 'Клиент $i', '+996700000${i.toString().padLeft(3, '0')}'),
      target
    ];
    Contact? selected;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async =>
                        selected = await pickContact(context, contacts),
                    child: const Text('Открыть'))))));
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '990 37 37 61');
    await tester.pumpAndSettle();
    expect(find.text(target.displayName), findsOneWidget);
    expect(tester.widget<Text>(find.text(target.primaryPhone!)).textDirection,
        TextDirection.ltr);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('contact-option-99')));
    await tester.pumpAndSettle();
    expect(selected?.id, target.id);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('name search and no results state are clear', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => pickContact(context, [
                          contact(1, 'Анна Клиент', '+996700000001'),
                          contact(2, 'Бек Клиент', '+996700000002')
                        ]),
                    child: const Text('Открыть'))))));
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'АННА');
    await tester.pumpAndSettle();
    expect(find.text('Анна Клиент'), findsOneWidget);
    expect(find.text('Бек Клиент'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Несуществующий');
    await tester.pumpAndSettle();
    expect(find.textContaining('Клиенты не найдены'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Закрыть'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
