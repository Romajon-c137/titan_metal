import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:custom_messenger/core/data/realtime_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('connects with a ticket, resumes from cursor and deduplicates events',
      () async {
    final server =
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: false);
    final eventReceived = Completer<RealtimeEvent>();
    final sockets = <WebSocket>[];
    String? requestedSince;
    String? cursorScope;
    int? savedCursor;
    var eventCount = 0;

    server.listen((request) async {
      if (request.uri.path == '/api/v1/realtime/ticket') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'ticket': 'one-time-ticket',
          'expires_in': 60,
          'latest_seq': 45,
        }));
        await request.response.close();
        return;
      }
      if (request.uri.path == '/ws/realtime') {
        expect(request.uri.queryParameters['ticket'], 'one-time-ticket');
        requestedSince = request.uri.queryParameters['since'];
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        final event = jsonEncode({
          'seq': 42,
          'type': 'message.created',
          'data': {'conversation_id': 7, 'message_id': 99},
        });
        socket.add(event);
        socket.add(event);
        return;
      }
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });

    final client = RealtimeClient(
      dio: Dio(
          BaseOptions(baseUrl: 'http://${server.address.host}:${server.port}')),
      readCursor: (scope) async {
        cursorScope = scope;
        return 41;
      },
      writeCursor: (scope, seq) async {
        cursorScope = scope;
        savedCursor = seq;
      },
      onEvent: (event) {
        eventCount++;
        if (!eventReceived.isCompleted) eventReceived.complete(event);
      },
    );

    addTearDown(() async {
      await client.dispose();
      for (final socket in sockets) {
        await socket.close();
      }
      await server.close(force: true);
    });

    await client.start(organizationId: 3, userId: 9);
    final event =
        await eventReceived.future.timeout(const Duration(seconds: 3));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(requestedSince, '41');
    expect(cursorScope, '3.9');
    expect(savedCursor, 42);
    expect(event.seq, 42);
    expect(event.type, 'message.created');
    expect(event.data['conversation_id'], 7);
    expect(eventCount, 1);
  });
}
