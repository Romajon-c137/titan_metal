import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Настройки окружения приложения. Значения приходят из main.dart через override.
class AppEnv {
  const AppEnv({
    required this.apiBaseUrl,
    required this.useFakeBackend,
  });

  const AppEnv.dev()
      : apiBaseUrl = 'http://localhost:8000',
        useFakeBackend = true;

  const AppEnv.prod({required this.apiBaseUrl}) : useFakeBackend = false;

  final String apiBaseUrl;
  final bool useFakeBackend;
}

/// Провайдер окружения: главные переопределения задаются в `main.dart`.
final envProvider = Provider<AppEnv>((ref) {
  throw StateError('envProvider is not overridden in ProviderScope');
});
