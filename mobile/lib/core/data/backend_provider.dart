import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/env.dart';
import '../session/token_storage.dart';
import 'backend.dart';
import 'http_backend.dart';
import 'session_interceptor.dart';

/// Рабочее приложение всегда использует настоящий HTTP backend.
final backendProvider = Provider<Backend>((ref) {
  final env = ref.watch(envProvider);
  final tokens = ref.watch(tokenStorageProvider);
  final dio = Dio(BaseOptions(
    baseUrl: env.apiBaseUrl,
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 20),
    headers: {'Accept': 'application/json'},
  ));
  final refreshDio = Dio(BaseOptions(
      baseUrl: env.apiBaseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20)));
  dio.interceptors.add(SessionInterceptor(dio, tokens, refreshDio));
  ref.onDispose(() {
    dio.close();
    refreshDio.close();
  });
  final backend = HttpBackend(dio: dio, tokens: tokens);
  ref.onDispose(backend.dispose);
  return backend;
});

/// Стрим изменений backend'а. Экраны используют его чтобы перечитаться после действий.
final backendChangesProvider =
    StreamProvider<void>((ref) => ref.watch(backendProvider).changes);

/// Refresh notification counts independently of the currently open screen.
final pendingNotificationsProvider = FutureProvider.autoDispose<int>((ref) {
  ref.watch(backendChangesProvider);
  return ref.watch(backendProvider).pendingRequestCount();
});
