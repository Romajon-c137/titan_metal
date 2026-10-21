import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../app/env.dart';
import '../errors/problem.dart';
import '../session/token_storage.dart';

/// Реальный HTTP-клиент на Dio. В fake-режиме приложение его не использует
/// и обращается напрямую к in-memory репозиториям.
class ApiClient {
  ApiClient({required Dio dio, required TokenStorage tokens})
      : _dio = dio,
        _tokens = tokens;

  final Dio _dio;
  final TokenStorage _tokens;
  final Uuid _uuid = const Uuid();

  static const _uuidHeader = 'X-Request-ID';
  static const _idempotency = 'Idempotency-Key';

  Future<Map<String, dynamic>> get(String path,
      {Map<String, dynamic>? query}) async {
    return _run(
        () => _dio.get<Map<String, dynamic>>(path, queryParameters: query));
  }

  Future<Map<String, dynamic>> post(
    String path, {
    Object? body,
    String? idempotencyKey,
    Map<String, dynamic>? query,
  }) async {
    return _run(
      () => _dio.post<Map<String, dynamic>>(
        path,
        data: body,
        queryParameters: query,
        options: Options(headers: {
          if (idempotencyKey != null) _idempotency: idempotencyKey
        }),
      ),
    );
  }

  Future<Map<String, dynamic>> patch(
    String path, {
    Object? body,
    String? idempotencyKey,
  }) async {
    return _run(
      () => _dio.patch<Map<String, dynamic>>(
        path,
        data: body,
        options: Options(headers: {
          if (idempotencyKey != null) _idempotency: idempotencyKey
        }),
      ),
    );
  }

  /// Свежий Idempotency-Key на новое действие пользователя.
  String newIdempotencyKey() => _uuid.v4();

  Future<Map<String, dynamic>> _run(
      Future<Response<Map<String, dynamic>>> Function() action) async {
    try {
      final response = await action();
      return response.data ?? const {};
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  Problem _asProblem(DioException e) {
    if (e.response?.data is Map<String, dynamic>) {
      return Problem.fromJson(e.response!.data as Map<String, dynamic>);
    }
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout) {
      return const NetworkProblem();
    }
    return Problem(
      code: 'internal_error',
      status: e.response?.statusCode ?? 0,
      title: 'Внутренняя ошибка',
      detail: e.message,
    );
  }

  Future<void> _attachAuth(RequestOptions o) async {
    o.headers[_uuidHeader] ??= _uuid.v4();
    final access = await _tokens.readAccess();
    if (access != null) o.headers['Authorization'] = 'Bearer $access';
  }

  void install() {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, handler) async {
          await _attachAuth(o);
          handler.next(o);
        },
      ),
    );
  }
}

final apiClientProvider = Provider<ApiClient>((ref) {
  final env = ref.watch(envProvider);
  final tokens = ref.watch(tokenStorageProvider);
  final dio = Dio(BaseOptions(
    baseUrl: env.apiBaseUrl,
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 20),
    headers: {'Accept': 'application/json'},
  ));
  final client = ApiClient(dio: dio, tokens: tokens)..install();
  return client;
});
