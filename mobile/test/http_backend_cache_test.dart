import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:custom_messenger/core/data/http_backend.dart';
import 'package:custom_messenger/core/session/token_storage.dart';

void main() {
  late Dio dio;
  late HttpBackend backend;
  late Map<String, int> requests;

  setUp(() {
    requests = {};
    dio = Dio(BaseOptions(baseUrl: 'https://example.invalid'));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      requests.update(options.path, (value) => value + 1, ifAbsent: () => 1);
      handler.resolve(Response<dynamic>(
        requestOptions: options,
        statusCode: 200,
        data: {'results': <Map<String, dynamic>>[]},
      ));
    }));
    backend = HttpBackend(
      dio: dio,
      tokens: TokenStorage(const FlutterSecureStorage()),
    );
  });

  tearDown(() {
    backend.dispose();
    dio.close(force: true);
  });

  test('reuses cached conversations until explicitly invalidated', () async {
    await backend.conversations();
    await backend.conversations();

    expect(requests['/api/v1/conversations'], 1);

    backend.invalidateConversationsCache();
    await backend.conversations();

    expect(requests['/api/v1/conversations'], 2);
  });

  test('invalidates only the affected conversation messages', () async {
    await backend.messagesFor(10);
    await backend.messagesFor(20);
    await backend.messagesFor(10);

    expect(requests['/api/v1/conversations/10/messages'], 1);
    expect(requests['/api/v1/conversations/20/messages'], 1);

    backend.invalidateMessagesCache(10);
    await backend.messagesFor(10);
    await backend.messagesFor(20);

    expect(requests['/api/v1/conversations/10/messages'], 2);
    expect(requests['/api/v1/conversations/20/messages'], 1);
  });

  test('fetching older history keeps the current page cached', () async {
    final anchors = <int?>[];
    dio.interceptors.clear();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final before = options.queryParameters['before_id'] as int?;
      anchors.add(before);
      handler.resolve(Response<dynamic>(
        requestOptions: options,
        statusCode: 200,
        data: {
          'results': [
            {'id': before == null ? 21 : 20, 'text': 'message'},
          ],
          'next_before_id': before == null ? 21 : null,
        },
      ));
    }));
    final latest = await backend.messagePage(10);
    final older = await backend.messagePage(10, beforeId: latest.nextBeforeId);
    expect(latest.messages.single.id, 21);
    expect(older.messages.single.id, 20);
    expect(older.nextBeforeId, isNull);
    expect((await backend.messagesFor(10)).single.id, 21);
    expect(anchors, [null, 21]);
  });

  test('an invalidated in-flight response cannot overwrite fresh cache',
      () async {
    final firstResponse = Completer<void>();
    var count = 0;
    final raceDio = Dio(BaseOptions(baseUrl: 'https://example.invalid'));
    raceDio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      count++;
      final data = {
        'results': [
          {
            'id': count,
            'title': count == 1 ? 'Старые данные' : 'Новые данные',
            'kind': 'private',
          }
        ]
      };
      if (count == 1) {
        firstResponse.future.then((_) => handler.resolve(Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: data,
            )));
      } else {
        handler.resolve(Response<dynamic>(
          requestOptions: options,
          statusCode: 200,
          data: data,
        ));
      }
    }));
    final raceBackend = HttpBackend(
      dio: raceDio,
      tokens: TokenStorage(const FlutterSecureStorage()),
    );
    addTearDown(() {
      raceBackend.dispose();
      raceDio.close(force: true);
    });

    final stale = raceBackend.conversations();
    await Future<void>.delayed(Duration.zero);
    raceBackend.invalidateConversationsCache();
    final fresh = await raceBackend.conversations();
    firstResponse.complete();
    await stale;
    final cached = await raceBackend.conversations();

    expect(count, 2);
    expect(fresh.single.title, 'Новые данные');
    expect(cached.single.title, 'Новые данные');
  });
}
