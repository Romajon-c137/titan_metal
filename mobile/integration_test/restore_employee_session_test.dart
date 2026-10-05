import 'package:custom_messenger/app/app.dart';
import 'package:custom_messenger/app/env.dart';
import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/session/token_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('restore approved employee session after native playback test', (tester) async {
    const password = String.fromEnvironment('LIVE_TEST_PASSWORD');
    expect(password, isNotEmpty);
    final container = ProviderContainer(overrides: [envProvider.overrideWithValue(const AppEnv.dev())]);
    final backend = container.read(backendProvider);
    await backend.login(phone: '+996700000002', password: password,
      deviceId: await container.read(tokenStorageProvider).ensureDeviceId());
    expect(backend.requireMe().role.name, 'employee');
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const CustomMessengerApp()));
    await tester.pump(const Duration(seconds: 1));
  });
}
