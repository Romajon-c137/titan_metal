import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class RealtimeEvent {
  const RealtimeEvent({
    required this.seq,
    required this.type,
    required this.data,
  });

  final int seq;
  final String type;
  final Map<String, dynamic> data;
}

typedef RealtimeCursorReader = Future<int?> Function(String scope);
typedef RealtimeCursorWriter = Future<void> Function(String scope, int seq);

class RealtimeClient {
  RealtimeClient({
    required Dio dio,
    required RealtimeCursorReader readCursor,
    required RealtimeCursorWriter writeCursor,
    required void Function(RealtimeEvent event) onEvent,
  })  : _dio = dio,
        _readCursor = readCursor,
        _writeCursor = writeCursor,
        _onEvent = onEvent;

  final Dio _dio;
  final RealtimeCursorReader _readCursor;
  final RealtimeCursorWriter _writeCursor;
  final void Function(RealtimeEvent event) _onEvent;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retryTimer;
  Future<void> _cursorWrites = Future<void>.value();
  String? _scope;
  int _lastSeq = 0;
  int _attempt = 0;
  int _generation = 0;
  bool _running = false;

  Future<void> start({required int organizationId, required int userId}) async {
    await stop();
    _running = true;
    final generation = ++_generation;
    _scope = '$organizationId.$userId';
    _lastSeq = await _readCursor(_scope!) ?? 0;
    if (_isCurrent(generation)) unawaited(_connect(generation));
  }

  Future<void> stop() async {
    _running = false;
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    final subscription = _subscription;
    final channel = _channel;
    _subscription = null;
    _channel = null;
    if (subscription != null) await subscription.cancel();
    await channel?.sink.close();
  }

  Future<void> dispose() => stop();

  bool _isCurrent(int generation) =>
      _running && generation == _generation && _scope != null;

  Future<void> _connect(int generation) async {
    try {
      final response = await _dio.post<dynamic>('/api/v1/realtime/ticket');
      if (!_isCurrent(generation)) return;
      final ticketData = response.data as Map<String, dynamic>;
      final ticket = ticketData['ticket'] as String?;
      final latestSeq = (ticketData['latest_seq'] as num?)?.toInt() ?? 0;
      if (ticket == null || ticket.isEmpty) {
        throw const FormatException('Realtime ticket is missing');
      }
      if (_lastSeq <= 0) {
        _lastSeq = latestSeq;
        _saveCursor(latestSeq);
        _onEvent(RealtimeEvent(
            seq: latestSeq, type: 'resync_required', data: const {}));
      }

      final base = Uri.parse(_dio.options.baseUrl);
      final uri = base.replace(
        scheme: base.scheme == 'https' ? 'wss' : 'ws',
        path: '/ws/realtime',
        queryParameters: {'ticket': ticket, 'since': '$_lastSeq'},
        fragment: '',
      );
      final channel = WebSocketChannel.connect(uri);
      await channel.ready.timeout(const Duration(seconds: 12));
      if (!_isCurrent(generation)) {
        await channel.sink.close();
        return;
      }

      _channel = channel;
      _attempt = 0;
      _subscription = channel.stream.listen(
        (raw) => _handle(raw, generation),
        onError: (_) => _scheduleReconnect(generation),
        onDone: () => _scheduleReconnect(generation),
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleReconnect(generation);
    }
  }

  void _handle(dynamic raw, int generation) {
    if (!_isCurrent(generation)) return;
    try {
      final decoded = jsonDecode(raw is String
          ? raw
          : utf8.decode((raw as List<dynamic>).cast<int>()));
      if (decoded is! Map) return;
      final payload = Map<String, dynamic>.from(decoded);
      if (payload['type'] == 'realtime.ready') {
        final latest = (payload['latest_seq'] as num?)?.toInt() ?? _lastSeq;
        if (latest < _lastSeq) {
          _lastSeq = latest;
          _saveCursor(latest);
          _onEvent(RealtimeEvent(
              seq: latest, type: 'resync_required', data: const {}));
          return;
        }
        if (payload['truncated'] == true) {
          if (latest > _lastSeq) {
            _lastSeq = latest;
            _saveCursor(latest);
          }
          _onEvent(RealtimeEvent(
              seq: _lastSeq, type: 'resync_required', data: const {}));
        } else if ((payload['replayed'] as num?)?.toInt() == 0) {
          if (latest > _lastSeq) {
            _lastSeq = latest;
            _saveCursor(latest);
          }
        }
        return;
      }

      final seq = (payload['seq'] as num?)?.toInt();
      final type = payload['type'] as String?;
      if (seq == null || type == null || seq <= _lastSeq) return;
      _lastSeq = seq;
      _saveCursor(seq);
      _onEvent(RealtimeEvent(
        seq: seq,
        type: type,
        data: payload['data'] is Map
            ? Map<String, dynamic>.from(payload['data'] as Map)
            : const {},
      ));
    } catch (_) {
      // A malformed event must not break the realtime stream.
    }
  }

  void _saveCursor(int seq) {
    final scope = _scope;
    if (scope == null) return;
    _cursorWrites = _cursorWrites
        .then((_) => _writeCursor(scope, seq))
        .catchError((Object _) {});
  }

  void _scheduleReconnect(int generation) {
    if (!_isCurrent(generation) || _retryTimer?.isActive == true) return;
    final channel = _channel;
    _channel = null;
    _subscription = null;
    unawaited(channel?.sink.close());
    const delays = [1, 2, 5, 10, 20, 30];
    final seconds = delays[_attempt.clamp(0, delays.length - 1)];
    if (_attempt < delays.length - 1) _attempt++;
    _retryTimer = Timer(Duration(seconds: seconds), () {
      _retryTimer = null;
      if (_isCurrent(generation)) unawaited(_connect(generation));
    });
  }
}
