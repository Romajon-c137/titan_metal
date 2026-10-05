import 'package:custom_messenger/design_system/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('field hint hides on focus and returns on blur dark=$dark',
        (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(MaterialApp(
          theme: dark ? buildDarkTheme() : buildLightTheme(),
          home: Scaffold(
              body: TextField(
                  focusNode: focus,
                  decoration: const InputDecoration(
                      labelText: 'Адрес', hintText: 'Улица и дом')))));
      Color? hintColor() {
        final text = tester.widget<Text>(find.text('Улица и дом'));
        return text.style?.color;
      }

      expect(hintColor(), isNot(Colors.transparent));
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(hintColor(), Colors.transparent);
      await tester.enterText(find.byType(TextField), 'Ош');
      expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          'Ош');
      await tester.enterText(find.byType(TextField), '');
      focus.unfocus();
      await tester.pumpAndSettle();
      expect(hintColor(), isNot(Colors.transparent));
      expect(tester.takeException(), isNull);
    });
  }
}
