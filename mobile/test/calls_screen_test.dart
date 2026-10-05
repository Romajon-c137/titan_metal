import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/calls/calls_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_backend.dart';

class _CallsBackend extends FakeBackend {
  @override
  Future<List<CallRecord>> calls(
          {String? query,
          String? direction,
          String? status,
          DateTime? from,
          DateTime? to}) async =>
      [
        CallRecord(
            id: 1,
            startedAt: DateTime.now(),
            direction: 'incoming',
            status: 'answered',
            source: '996550939366',
            destination: '202',
            clientPhone: '996550939366',
            employeeExtension: '202',
            employee: const UserBrief(id: 2, fullName: 'Мастер'),
            contact: null,
            duration: 40,
            billsec: 28,
            recordingAvailable: true),
      ];
}

void main() {
  testWidgets('calls screen renders real call fields without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(_CallsBackend())],
        child: const MaterialApp(home: CallsScreen())));
    await tester.pumpAndSettle();
    expect(find.text('996550939366'), findsOneWidget);
    expect(find.text('Слушать'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Запись включена'), findsNothing);
    await tester.tap(find.byTooltip('Поиск'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '202');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('Закрыть поиск'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
