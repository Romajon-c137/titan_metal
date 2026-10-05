import 'package:custom_messenger/design_system/widgets/phone_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('fixed country prefix normalizes local and pasted numbers',
      (tester) async {
    final controller = TextEditingController();
    final form = GlobalKey<FormState>();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Form(
      key: form,
      child: PhoneField(controller: controller, fixedKyrgyzPrefix: true),
    ))));
    expect(find.text('+996'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '0555123456');
    expect(controller.text, '555123456');
    expect(form.currentState!.validate(), isTrue);
    await tester.enterText(find.byType(TextFormField), '+996 (700) 123-456');
    expect(controller.text, '700123456');
    await tester.enterText(find.byType(TextFormField), '0');
    expect(controller.text, isEmpty);
    expect(find.text('+996'), findsOneWidget);
    expect(form.currentState!.validate(), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
