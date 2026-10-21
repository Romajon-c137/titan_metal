import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:custom_messenger/app/router.dart';
import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/data/http_backend.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/core/session/token_storage.dart';
import 'support/fake_backend.dart';

class _RestoringBackend extends HttpBackend {
  _RestoringBackend(this.user)
      : super(dio: Dio(), tokens: TokenStorage(const FlutterSecureStorage()));
  final Me user;
  final ready = Completer<void>();
  Me? restored;
  @override
  Me? get currentMe => restored;
  @override
  Future<void> restoreSession() async {
    await ready.future;
    restored = user;
  }

  @override
  Future<OrderCounts> orderCounts() async => const OrderCounts(
      newCount: 0, inProgress: 0, review: 0, completed: 0, cancelled: 0);
  @override
  Future<List<Order>> listOrders(
          {Set<OrderStatus>? statuses,
          int? districtId,
          int? contactId,
          bool onlyMine = false}) async =>
      [];
  @override
  Future<List<District>> districts() async => [];
  @override
  Future<int> pendingRequestCount() async => 0;
}

void main() {
  testWidgets('saved session waits for restoration without showing login',
      (tester) async {
    final fake = FakeBackend();
    await tester.runAsync(() => fake.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    final backend = _RestoringBackend(fake.requireMe());
    final container = ProviderContainer(
        overrides: [backendProvider.overrideWithValue(backend)]);
    addTearDown(container.dispose);
    addTearDown(backend.dispose);
    final router = container.read(appRouterProvider);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: MaterialApp.router(routerConfig: router)));
    await tester.pump();
    expect(router.routeInformationProvider.value.uri.path, AppRoutes.startup);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    backend.ready.complete();
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, AppRoutes.home);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
