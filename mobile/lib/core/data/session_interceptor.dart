import 'package:dio/dio.dart';
import '../session/token_storage.dart';

class SessionInterceptor extends Interceptor {
  SessionInterceptor(this.dio, this.tokens, this.refreshDio);
  final Dio dio;
  final Dio refreshDio;
  final TokenStorage tokens;
  Future<void>? _refresh;
  static const publicPaths = {
    '/api/v1/auth/login',
    '/api/v1/auth/refresh',
    '/api/v1/auth/otp/request',
    '/api/v1/auth/otp/verify',
    '/api/v1/auth/password/set',
  };

  @override
  void onRequest(
      RequestOptions request, RequestInterceptorHandler handler) async {
    if (!publicPaths.contains(request.uri.path)) {
      final access = await tokens.readAccess();
      if (access != null && access.isNotEmpty)
        request.headers['Authorization'] = 'Bearer $access';
    }
    handler.next(request);
  }

  Future<void> _renew() async {
    final generation = tokens.generation;
    final refresh = await tokens.readRefresh();
    if (refresh == null || refresh.isEmpty) throw StateError('Требуется вход');
    final response = await refreshDio.post<Map<String, dynamic>>(
        '/api/v1/auth/refresh',
        data: {'refresh': refresh});
    if (tokens.generation != generation) throw StateError('Сессия завершена');
    final data = response.data!;
    await tokens.save(
        access: data['access'] as String, refresh: data['refresh'] as String);
  }

  @override
  void onError(DioException error, ErrorInterceptorHandler handler) async {
    final request = error.requestOptions;
    if (error.response?.statusCode != 401 ||
        publicPaths.contains(request.uri.path) ||
        request.extra['sessionRetried'] == true) {
      handler.next(error);
      return;
    }
    try {
      final current = await tokens.readAccess();
      if (current == null ||
          request.headers['Authorization'] == 'Bearer $current') {
        final pending = _refresh ??= _renew();
        try {
          await pending;
        } finally {
          if (identical(_refresh, pending)) _refresh = null;
        }
      }
      final data = request.data;
      final retry = request.copyWith(
          data: data is FormData ? data.clone() : data,
          extra: {...request.extra, 'sessionRetried': true});
      handler.resolve(await dio.fetch<dynamic>(retry));
    } on DioException catch (refreshError) {
      // Preserve transient refresh failures so the backend does not log out on 401.
      handler.next(
          refreshError.response?.statusCode == 401 ? error : refreshError);
    } catch (_) {
      handler.next(error);
    }
  }
}
