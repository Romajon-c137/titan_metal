import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:custom_messenger/core/data/session_interceptor.dart';
import 'package:custom_messenger/core/session/token_storage.dart';

class _Tokens extends TokenStorage {
  _Tokens() : super(const FlutterSecureStorage());
  String access = 'expired', refresh = 'refresh';
  @override
  Future<String?> readAccess() async => access;
  @override
  Future<String?> readRefresh() async => refresh;
  @override
  Future<void> save({required String access, required String refresh}) async {
    this.access = access;
    this.refresh = refresh;
  }
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream,
          Future<void>? cancel) =>
      respond(options);
  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object data) =>
    ResponseBody.fromString(jsonEncode(data), status, headers: {
      Headers.contentTypeHeader: ['application/json']
    });

void main() {
  test('concurrent expired requests share refresh and keep idempotency keys',
      () async {
    final tokens = _Tokens();
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'));
    final refresh = Dio(BaseOptions(baseUrl: 'https://example.invalid'));
    int renewals = 0;
    refresh.httpClientAdapter = _Adapter((request) async {
      renewals++;
      expect(request.headers['Authorization'], isNull);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      return _json(200, {'access': 'fresh', 'refresh': 'rotated'});
    });
    dio.httpClientAdapter = _Adapter((request) async {
      if (request.headers['Authorization'] != 'Bearer fresh')
        return _json(401, {});
      expect(request.headers['Idempotency-Key'], 'same-key');
      return _json(200, {'ok': true});
    });
    dio.interceptors.add(SessionInterceptor(dio, tokens, refresh));
    final results = await Future.wait(List.generate(
        2,
        (_) => dio.post<Map<String, dynamic>>('/api/v1/conversations/1/messages',
            data: {'text': 'test'},
            options: Options(headers: {'Idempotency-Key': 'same-key'}))));
    expect(results.every((response) => response.statusCode == 200), isTrue);
    expect(renewals, 1);
    expect(tokens.refresh, 'rotated');
  });
  test('public login does not receive stored expired bearer', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'));
    dio.httpClientAdapter = _Adapter((request) async {
      expect(request.headers['Authorization'], isNull);
      return _json(200, {});
    });
    dio.interceptors.add(SessionInterceptor(dio, _Tokens(), Dio()));
    await dio.post<Map<String, dynamic>>('/api/v1/auth/login', data: {});
  });
}
