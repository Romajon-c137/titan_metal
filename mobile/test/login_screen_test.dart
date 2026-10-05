import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/session/session_controller.dart';
import 'package:custom_messenger/core/session/token_storage.dart';
import 'package:custom_messenger/features/auth/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

class _Storage extends TokenStorage {
  _Storage() : super(const FlutterSecureStorage());
  @override
  Future<String> ensureDeviceId() async => 'demo-device';
}

void main() {
  testWidgets('employee login uses own password and hides code activation',
      (tester) async {
    final backend = FakeBackend();
    final container = ProviderContainer(overrides: [
      backendProvider.overrideWithValue(backend),
      tokenStorageProvider.overrideWithValue(_Storage()),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const MaterialApp(home: LoginScreen())));
    final fields = find.byType(TextFormField);
    expect(
        tester.widget<TextFormField>(fields.at(0)).controller!.text, isEmpty);
    expect(
        tester.widget<TextFormField>(fields.at(1)).controller!.text, isEmpty);
    expect(find.text('Первый вход — получить код'), findsNothing);
    await tester.enterText(fields.at(0), '+996700000002');
    await tester.enterText(fields.at(1), 'wrong-password');
    await tester.tap(find.text('Войти'));
    await tester.pumpAndSettle();
    expect(container.read(sessionControllerProvider).isAuthenticated, isFalse);
    await tester.enterText(fields.at(1), 'employee1');
    await tester.tap(find.byTooltip('Показать пароль'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField).at(1)).obscureText,
        isFalse);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(container.read(sessionControllerProvider).isAuthenticated, isTrue);
    expect(container.read(sessionControllerProvider).isAdmin, isFalse);
    expect(tester.takeException(), isNull);
  });
}
