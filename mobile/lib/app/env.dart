import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Настройки окружения приложения. Значения приходят из main.dart через override.
class AppEnv {
  const AppEnv({
    required this.apiBaseUrl,
  });

  const AppEnv.dev()
      : apiBaseUrl = const String.fromEnvironment(
          'API_BASE_URL',
          defaultValue: 'https://api.nerj.glasscenter.kg',
        );

  const AppEnv.prod({required this.apiBaseUrl});

  final String apiBaseUrl;
}

/// Провайдер окружения: главные переопределения задаются в `main.dart`.
final envProvider = Provider<AppEnv>((ref) {
  throw StateError('envProvider is not overridden in ProviderScope');
});
