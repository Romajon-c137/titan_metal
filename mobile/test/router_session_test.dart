import 'support/fake_backend.dart';
import 'package:custom_messenger/app/env.dart';
import 'package:custom_messenger/app/router.dart';
import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/session/session_controller.dart';
import 'package:custom_messenger/features/chats/chats_screen.dart';
import 'package:custom_messenger/features/orders/orders_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('authenticated user can switch between chats and orders',
      (tester) async {
    final container = ProviderContainer(overrides: [
      envProvider.overrideWithValue(const AppEnv.dev()),
      backendProvider.overrideWithValue(FakeBackend()),
    ]);
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    final backend = container.read(backendProvider);
    await tester.runAsync(() => backend.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    container
        .read(sessionControllerProvider.notifier)
        .setMe(backend.requireMe());
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    router.go(AppRoutes.chats);
    await tester.pumpAndSettle();
    expect(find.byType(ChatsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    router.go(AppRoutes.orders);
    await tester.pumpAndSettle();
    expect(find.byType(OrdersScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
      'employee can open requests but cannot create orders or edit contacts',
      (tester) async {
    final backend = FakeBackend();
    final container = ProviderContainer(overrides: [
      envProvider.overrideWithValue(const AppEnv.dev()),
      backendProvider.overrideWithValue(backend),
    ]);
    addTearDown(container.dispose);
    await tester.runAsync(() => backend.login(
        phone: '+996700000002',
        password: 'employee1',
        deviceId: 'demo-device'));
    container
        .read(sessionControllerProvider.notifier)
        .setMe(backend.requireMe());
    final router = container.read(appRouterProvider);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    router.go(AppRoutes.requests);
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, AppRoutes.requests);
    router.go(AppRoutes.calls);
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, AppRoutes.chats);
    for (final path in [
      AppRoutes.createOrder,
      AppRoutes.contactEdit(1),
      '/more/contacts',
      AppRoutes.administration
    ]) {
      router.go(path);
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, AppRoutes.home);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  test('router survives login and subsequent session updates', () async {
    final container = ProviderContainer(overrides: [
      envProvider.overrideWithValue(const AppEnv.dev()),
      backendProvider.overrideWithValue(FakeBackend()),
    ]);
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    final backend = container.read(backendProvider);
    await backend.login(
      phone: '+996700000001',
      password: 'admin1234',
      deviceId: 'demo-device',
    );
    final controller = container.read(sessionControllerProvider.notifier);
    controller.setMe(backend.requireMe());
    expect(container.read(appRouterProvider), same(router));
    controller.setMe(backend.requireMe());
    expect(container.read(appRouterProvider), same(router));
    expect(container.read(sessionControllerProvider).isAuthenticated, isTrue);
  });
}
