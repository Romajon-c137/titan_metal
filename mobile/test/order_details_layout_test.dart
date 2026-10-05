import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/design_system/theme.dart';
import 'package:custom_messenger/features/orders/order_details_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

void main() {
  for (final employee in [false, true]) {
    testWidgets('order detail sections fit phone employee=$employee',
        (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = FakeBackend();
      await tester.runAsync(() => backend.login(
          phone: employee ? '+996700000002' : '+996700000001',
          password: employee ? 'employee1' : 'admin1234',
          deviceId: 'demo-device'));
      await tester.pumpWidget(ProviderScope(
          overrides: [backendProvider.overrideWithValue(backend)],
          child: MaterialApp(
              theme: buildLightTheme(),
              home: const OrderDetailsScreen(orderId: 1))));
      await tester.pumpAndSettle();
      if (employee) {
        expect(find.textContaining('Полные данные'), findsOneWidget);
        expect(find.text('Клиент'), findsNothing);
      } else {
        expect(find.text('Клиент'), findsOneWidget);
        expect(find.text('Что нужно сделать'), findsOneWidget);
        expect(find.text('Где выполнить'), findsOneWidget);
      }
      await tester.ensureVisible(find.text('Действия'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
