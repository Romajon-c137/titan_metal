import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:http_parser/http_parser.dart';
import 'package:mime/mime.dart';

import '../errors/problem.dart';
import '../models/models.dart';
import '../session/token_storage.dart';
import 'backend.dart';
import 'session_interceptor.dart';

/// HTTP-реализация Backend. Работает по контракту openapi.yaml.
class HttpBackend implements Backend {
  HttpBackend({required Dio dio, required TokenStorage tokens})
      : _dio = dio,
        _tokens = tokens;

  final Dio _dio;
  final TokenStorage _tokens;
  final Uuid _uuid = const Uuid();
  final _bus = StreamController<void>.broadcast();

  Me? _me;
  int _sessionEpoch = 0;

  @override
  Stream<void> get changes => _bus.stream;
  void _emit() {
    if (!_bus.isClosed) _bus.add(null);
  }

  void dispose() => _bus.close();

  @override
  Me? get currentMe => _me;

  @override
  Me requireMe() {
    final m = _me;
    if (m == null)
      throw Problem.local(
          code: 'not_authenticated', title: 'Требуется вход', status: 401);
    return m;
  }

  Future<T> _run<T>(Future<Response<dynamic>> Function() action,
      T Function(Map<String, dynamic>) parse) async {
    try {
      final r = await action();
      final data = r.data;
      if (data is Map<String, dynamic>) return parse(data);
      if (data == null || (data is String && data.isEmpty)) {
        return parse(<String, dynamic>{});
      }
      return parse(<String, dynamic>{});
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  Future<List<T>> _runList<T>(Future<Response<dynamic>> Function() action,
      T Function(Map<String, dynamic>) itemParse) async {
    try {
      var response = await action();
      final items = <T>[];
      final seen = <String>{};
      while (true) {
        final data = response.data;
        final list = data is Map<String, dynamic>
            ? (data['results'] as List? ?? const [])
            : (data as List? ?? const []);
        items.addAll(list.cast<Map<String, dynamic>>().map(itemParse));
        final cursor = data is Map<String, dynamic>
            ? data['next_cursor'] as String?
            : null;
        if (cursor == null || cursor.isEmpty || !seen.add(cursor)) break;
        response = await _dio.fetch<dynamic>(response.requestOptions.copyWith(
          queryParameters: {
            ...response.requestOptions.queryParameters,
            'cursor': cursor
          },
        ));
      }
      return items;
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  Problem _asProblem(DioException e) {
    if (e.response?.statusCode == 401 &&
        _me != null &&
        !SessionInterceptor.publicPaths.contains(e.requestOptions.uri.path)) {
      _me = null;
      unawaited(_tokens.clear());
      _emit();
    }
    final data = e.response?.data;
    if (data is Map<String, dynamic>) return Problem.fromJson(data);
    if (data is String && data.isNotEmpty) {
      try {
        return Problem.fromJson(jsonDecode(data) as Map<String, dynamic>);
      } catch (_) {/* ignore */}
    }
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout) {
      return const NetworkProblem();
    }
    return Problem(
        code: 'internal_error',
        status: e.response?.statusCode ?? 0,
        title: 'Ошибка сети',
        detail: e.message);
  }

  @override
  Future<Map<String, dynamic>> administrationRead(String path) => _run(
      () => _dio.get<dynamic>('/api/v1/administration/$path'), (data) => data);
  @override
  Future<Map<String, dynamic>> administrationWrite(
      String path, Map<String, dynamic> fields,
      {bool create = false}) async {
    final result = await _run(
        () => create
            ? _dio.post<dynamic>('/api/v1/administration/$path',
                data: fields, options: _idem())
            : _dio.patch<dynamic>('/api/v1/administration/$path', data: fields),
        (data) => data);
    if (path.startsWith('team/') &&
        result['id'] == _me?.id &&
        !fields.containsKey('password') &&
        result['phone'] == _me?.phone &&
        !path.endsWith('/revoke')) {
      await _refreshMe();
    }
    _emit();
    return result;
  }

  Options _idem() => Options(headers: {'Idempotency-Key': _uuid.v4()});

  // ---- auth ------------------------------------------------------------

  @override
  Future<Object> login(
      {required String phone,
      required String password,
      required String deviceId}) async {
    try {
      final r = await _dio.post<dynamic>('/api/v1/auth/login', data: {
        'phone': phone,
        'password': password,
        'device': {
          'device_id': deviceId,
          'platform':
              defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
          'app_version': '1.0'
        },
      });
      final data = r.data as Map<String, dynamic>;
      if (r.statusCode == 202 || data.containsKey('challenge_id')) {
        return data;
      }
      await _finishLogin(data);
      return data;
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  Future<void> _finishLogin(Map<String, dynamic> data) async {
    final access = data['access'] as String?;
    final refresh = data['refresh'] as String?;
    if (access != null && refresh != null) {
      await _tokens.save(access: access, refresh: refresh);
    }
    if (data['user'] is Map<String, dynamic>) {
      _me = Me.fromJson(data['user'] as Map<String, dynamic>);
    } else {
      await _refreshMe();
    }
    _emit();
  }

  Future<void> _refreshMe() async {
    final epoch = _sessionEpoch;
    try {
      final r = await _dio.get<dynamic>('/api/v1/me');
      if (epoch == _sessionEpoch)
        _me = Me.fromJson(r.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  Future<void> restoreSession() async {
    if (await _tokens.readAccess() == null &&
        await _tokens.readRefresh() == null) return;
    try {
      await _refreshMe();
      _emit();
    } on Problem catch (error) {
      if (error.status != 401) rethrow;
      await _tokens.clear();
      _me = null;
    }
  }

  @override
  Future<Map<String, dynamic>> otpRequest(
      {required String phone,
      required String purpose,
      required String deviceId}) async {
    try {
      final r = await _dio.post<dynamic>('/api/v1/auth/otp/request', data: {
        'phone': phone,
        'purpose': purpose,
        'device': {
          'device_id': deviceId,
          'platform':
              defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
          'app_version': '1.0'
        },
      });
      return (r.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  @override
  Future<Map<String, dynamic>> otpVerify(
      {required String challengeId, required String code}) async {
    try {
      final r = await _dio.post<dynamic>('/api/v1/auth/otp/verify',
          data: {'challenge_id': challengeId, 'code': code});
      final data = r.data as Map<String, dynamic>;
      if (data['tokens'] is Map<String, dynamic>) {
        await _finishLogin(data['tokens'] as Map<String, dynamic>);
      }
      return data;
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  @override
  Future<Map<String, dynamic>> passwordSet(
      {required String token, required String password}) async {
    try {
      final r = await _dio.post<dynamic>('/api/v1/auth/password/set',
          data: {'password_setup_token': token, 'password': password});
      await _finishLogin(r.data as Map<String, dynamic>);
      return r.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  @override
  Future<void> logout() async {
    _sessionEpoch++;
    _me = null;
    _emit();
    final refresh = await _tokens.readRefresh();
    final access = await _tokens.readAccess();
    await _tokens.clear();
    try {
      if (refresh != null) {
        await _dio.post<dynamic>('/api/v1/auth/logout',
            data: {'refresh': refresh},
            options: Options(headers: {
              'Idempotency-Key': _uuid.v4(),
              if (access != null) 'Authorization': 'Bearer $access',
            }));
      }
    } catch (_) {/* Local logout has already completed. */}
  }

  // ---- refs ------------------------------------------------------------

  @override
  Future<List<District>> districts() =>
      _runList(() => _dio.get<dynamic>('/api/v1/districts'), District.fromJson);

  @override
  Future<List<Contact>> contacts({String? query}) => _runList(
      () => _dio.get<dynamic>('/api/v1/contacts', queryParameters: {
            if (query != null && query.isNotEmpty) 'query': query
          }),
      Contact.fromJson);

  @override
  Future<List<Employee>> employees({String? query, MasterGroup? workGroup}) =>
      _runList(
          () => _dio.get<dynamic>('/api/v1/employees', queryParameters: {
                if (query != null && query.isNotEmpty) 'query': query,
                if (workGroup != null) 'work_group': workGroup.wire,
              }),
          Employee.fromJson);

  @override
  Future<List<CallRecord>> calls({
    String? query,
    String? direction,
    String? status,
    DateTime? from,
    DateTime? to,
  }) =>
      _runList(
          () => _dio.get<dynamic>('/api/v1/calls', queryParameters: {
                if (query != null && query.isNotEmpty) 'query': query,
                if (direction != null && direction != 'all')
                  'direction': direction,
                if (status != null && status != 'all') 'status': status,
                if (from != null)
                  'from': from.toIso8601String().substring(0, 10),
                if (to != null) 'to': to.toIso8601String().substring(0, 10),
                'limit': 100,
              }),
          CallRecord.fromJson);

  @override
  Future<String> callRecordingUrl(int callId) => _run(
      () => _dio.post<dynamic>('/api/v1/calls/$callId/recording-ticket'),
      (json) => json['url'] as String);

  @override
  Future<Contact> createContact(
      {required String displayName,
      required String phone,
      String note = '',
      bool createWhatsappChat = false}) async {
    final contact = await _run(
        () => _dio.post<dynamic>('/api/v1/contacts',
            data: {
              'display_name': displayName,
              'phone': phone,
              'note': note,
              'create_whatsapp_chat': createWhatsappChat
            },
            options: _idem()),
        Contact.fromJson);
    _emit();
    return contact;
  }

  @override
  Future<WhatsAppCheckResult> checkWhatsApp(String phone) => _run(
      () => _dio.post<dynamic>('/api/v1/contacts/check-whatsapp',
          data: {'phone': phone}),
      (json) => WhatsAppCheckResult(
          phone: (json['phone'] as String?) ?? phone,
          availability: switch (json['status']) {
            'available' => WhatsAppAvailability.available,
            'unavailable' => WhatsAppAvailability.unavailable,
            _ => WhatsAppAvailability.unknown,
          }));

  @override
  Future<Contact> getContact(int id) =>
      _run(() => _dio.get<dynamic>('/api/v1/contacts/$id'), Contact.fromJson);

  @override
  Future<Contact> contactFromChat(int conversationId) => _run(
      () => _dio.post<dynamic>('/api/v1/conversations/$conversationId/contact',
          options: _idem()),
      Contact.fromJson);

  @override
  Future<Contact> saveContact(
      {required int id, required String displayName, String note = ''}) async {
    final contact = await _run(
        () => _dio.patch<dynamic>('/api/v1/contacts/$id',
            data: {'display_name': displayName, 'note': note},
            options: _idem()),
        Contact.fromJson);
    _emit();
    return contact;
  }

  // ---- orders ----------------------------------------------------------

  @override
  Future<List<Order>> listOrders(
      {Set<OrderStatus>? statuses,
      int? districtId,
      int? contactId,
      bool onlyMine = false}) {
    final params = <String, dynamic>{};
    if (statuses != null && statuses.isNotEmpty)
      params['status'] = statuses.map((s) => s.wire).join(',');
    if (districtId != null) params['district_id'] = districtId;
    if (contactId != null) params['contact_id'] = contactId;
    if (onlyMine) params['assignee'] = 'me';
    return _runList(
        () => _dio.get<dynamic>('/api/v1/orders', queryParameters: params),
        Order.fromJson);
  }

  @override
  Future<Order> getOrder(int id) =>
      _run(() => _dio.get<dynamic>('/api/v1/orders/$id'), Order.fromJson);

  @override
  Future<OrderCounts> orderCounts() => _run(
      () => _dio.get<dynamic>('/api/v1/orders/counts'), OrderCounts.fromJson);

  @override
  Future<Order> createOrder({
    required String title,
    required MasterGroup workGroup,
    required String description,
    required int districtId,
    required String address,
    required int contactId,
    int? conversationId,
    int totalAmount = 0,
    int advanceAmount = 0,
    int employeeAmount = 0,
  }) async {
    final result = await _run(
      () => _dio.post<dynamic>('/api/v1/orders',
          data: {
            'title': title,
            'work_group': workGroup.wire,
            'description': description,
            'district_id': districtId,
            'address': address,
            'contact_id': contactId,
            if (conversationId != null) 'conversation_id': conversationId,
            'total_amount': totalAmount,
            'advance_amount': advanceAmount,
            'employee_amount': employeeAmount,
          },
          options: _idem()),
      Order.fromJson,
    );
    _emit();
    return result;
  }

  @override
  Future<Order> editOrder(
      {required int id,
      required int version,
      Map<String, dynamic> fields = const {}}) async {
    final body = {'version': version, ...fields};
    final result = await _run(
        () => _dio.patch<dynamic>('/api/v1/orders/$id',
            data: body, options: _idem()),
        Order.fromJson);
    _emit();
    return result;
  }

  Future<Order> _action(
      int id, String action, Map<String, dynamic>? body) async {
    final result = await _run(
      () => _dio.post<dynamic>('/api/v1/orders/$id/$action',
          data: body ?? const {}, options: _idem()),
      Order.fromJson,
    );
    _emit();
    return result;
  }

  @override
  Future<Order> takeOrder(int id) => _action(id, 'take', null);

  @override
  Future<Order> assignOrder(
          {required int id,
          required int assigneeId,
          bool asExtra = false,
          int? requestId}) =>
      _action(id, 'assign', {'assignee_id': assigneeId});

  @override
  Future<Order> unassignOrder({required int id, required String reason}) =>
      _action(id, 'unassign', {'reason': reason});

  @override
  Future<Order> submitOrder({required int id, String comment = ''}) =>
      _action(id, 'submit', {'comment': comment});

  @override
  Future<Order> approveOrder(
          {required int id, required int finalAmount, String comment = ''}) =>
      _action(id, 'approve', {
        'final_amount': finalAmount,
        'comment': comment,
      });

  @override
  Future<Order> returnOrder(
          {required int id, required String reason, required bool toPool}) =>
      _action(id, 'return', {'reason': reason, 'to_pool': toPool});

  @override
  Future<Order> cancelOrder({required int id, required String reason}) =>
      _action(id, 'cancel', {'reason': reason});

  // ---- requests --------------------------------------------------------

  @override
  Future<List<OrderRequest>> listRequests(
      {Set<RequestStatus>? statuses, Set<RequestKind>? kinds}) {
    final params = <String, dynamic>{};
    if (statuses != null && statuses.isNotEmpty)
      params['status'] = statuses.map((s) => s.wire).join(',');
    if (kinds != null && kinds.isNotEmpty)
      params['kind'] = kinds.map((k) => k.wire).join(',');
    return _runList(
        () => _dio.get<dynamic>('/api/v1/order-requests',
            queryParameters: params),
        OrderRequest.fromJson);
  }

  @override
  Future<OrderRequest> getRequest(int id) => _run(
      () => _dio.get<dynamic>('/api/v1/order-requests/$id'),
      OrderRequest.fromJson);

  @override
  Future<int> pendingRequestCount() async {
    try {
      final r = await _dio.get<dynamic>('/api/v1/order-requests/counts');
      final data = r.data as Map<String, dynamic>;
      return (data['pending'] as num?)?.toInt() ?? 0;
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  @override
  Future<OrderRequest> createRequest({
    required int orderId,
    required RequestKind kind,
    required String comment,
    Map<String, dynamic>? changes,
  }) async {
    final result = await _run(
      () => _dio.post<dynamic>('/api/v1/orders/$orderId/requests',
          data: {
            'kind': kind.wire,
            'comment': comment,
            if (changes != null) 'changes': changes
          },
          options: _idem()),
      OrderRequest.fromJson,
    );
    _emit();
    return result;
  }

  Future<OrderRequest> _requestAction(
      int id, String action, Map<String, dynamic>? body) async {
    final result = await _run(
      () => _dio.post<dynamic>('/api/v1/order-requests/$id/$action',
          data: body ?? const {}, options: _idem()),
      OrderRequest.fromJson,
    );
    _emit();
    return result;
  }

  @override
  Future<OrderRequest> approveRequest(int id,
          {String comment = '', String? cancelAction}) =>
      _requestAction(id, 'approve', {
        'comment': comment,
        if (cancelAction != null) 'cancel_action': cancelAction,
      });

  @override
  Future<OrderRequest> rejectRequest(int id, {required String reason}) =>
      _requestAction(id, 'reject', {'reason': reason});

  @override
  Future<OrderRequest> withdrawRequest(int id) =>
      _requestAction(id, 'withdraw', null);

  // ---- chats -----------------------------------------------------------

  Future<void> sendStructuredMessage(
      int conversationId, Map<String, dynamic> data) async {
    try {
      await _dio.post<dynamic>('/api/v1/conversations/$conversationId/messages',
          data: {...data, 'client_message_id': _uuid.v4()}, options: _idem());
      _emit();
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  Future<void> markChatRead(int conversationId) async {
    try {
      await _dio.post<dynamic>('/api/v1/conversations/$conversationId/read');
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  Future<void> messageAction(int conversationId, int messageId, String action,
      {String? text}) async {
    try {
      await _dio.post<dynamic>(
          '/api/v1/conversations/$conversationId/messages/$messageId/$action',
          data: {if (text != null) 'text': text},
          options: _idem());
      _emit();
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  @override
  Future<List<Conversation>> conversations() async {
    try {
      final r = await _dio.get<dynamic>('/api/v1/conversations');
      final data = r.data as Map<String, dynamic>;
      final list =
          (data['results'] as List? ?? const []).cast<Map<String, dynamic>>();
      return list.map(_convFromJson).toList();
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  @override
  Future<ChatCallPlan> chatCallTarget(int conversationId) => _run(
        () => _dio
            .get<dynamic>('/api/v1/conversations/$conversationId/call-target'),
        (data) => ChatCallPlan(
          mode: data['mode'] as String? ?? 'zoiper',
          phone: data['phone'] as String? ?? '',
        ),
      );

  @override
  Future<void> startChatCall(int conversationId) => _run(
        () => _dio
            .post<dynamic>('/api/v1/conversations/$conversationId/call-target'),
        (_) {},
      );

  @override
  Future<ChatMessage?> latestChatLocation(int conversationId) => _run(
      () => _dio.get<dynamic>('/api/v1/conversations/$conversationId/location'),
      (data) => data['location'] is Map<String, dynamic>
          ? _msgFromJson(data['location'] as Map<String, dynamic>)
          : null);

  Conversation _convFromJson(Map<String, dynamic> j) {
    DateTime? lastAt = j['last_message_at'] is String
        ? DateTime.parse(j['last_message_at'] as String)
        : null;
    return Conversation(
      id: (j['id'] as num).toInt(),
      title: ((j['title'] as String?)?.trim().isNotEmpty == true)
          ? (j['title'] as String).trim()
          : '+${(j['wa_chat_id'] as String? ?? '').split('@').first}',
      phone: _me?.role != Role.admin ||
              (j['wa_chat_id'] as String? ?? '').isEmpty ||
              j['kind'] == 'group'
          ? ''
          : '+${(j['wa_chat_id'] as String? ?? '').split('@').first}',
      isGroup: j['kind'] == 'group',
      connectionState: j['connection_state'] as String? ?? '',
      avatarUrl: j['avatar_url'] as String? ?? '',
      latestOrderStatus: OrderStatus.values
          .where((s) => s.wire == j['latest_order_status'])
          .firstOrNull,
      lastMessagePreview: (j['last_message_preview'] as String?) ?? '',
      lastMessageAt: lastAt,
      unreadCount: (j['unread_count'] as num?)?.toInt() ?? 0,
      contactId: (j['contact_id'] as num?)?.toInt(),
    );
  }

  @override
  Future<List<ChatMessage>> messagesFor(int conversationId) async {
    try {
      final r = await _dio
          .get<dynamic>('/api/v1/conversations/$conversationId/messages');
      final list =
          ((r.data as Map<String, dynamic>)['results'] as List? ?? const [])
              .cast<Map<String, dynamic>>();
      return list.map(_msgFromJson).toList().reversed.toList();
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  ChatMessage _msgFromJson(Map<String, dynamic> j) {
    DateTime ts;
    final rawTs = j['provider_timestamp'] ?? j['created_at'];
    ts = rawTs is String ? DateTime.parse(rawTs) : DateTime.now();
    return ChatMessage(
      id: (j['id'] as num).toInt(),
      text: (j['text'] as String?) ?? '',
      direction: (j['direction'] as String?) ?? 'in',
      createdAt: ts,
      status: (j['status'] as String?) ?? 'sent',
      senderName: j['sender_full_name'] as String?,
      callStatus: j['call_status'] as String?,
      type: (j['type'] as String?) ?? 'text',
      mediaUrl: j['media_url'] as String?,
      thumbnailUrl: j['thumbnail_url'] as String?,
      fileName: j['file_name'] as String?,
      sizeBytes: (j['size_bytes'] as num?)?.toInt(),
      durationMs: (j['duration_ms'] as num?)?.toInt(),
      latitude: (j['latitude'] as num?)?.toDouble(),
      longitude: (j['longitude'] as num?)?.toDouble(),
      locationName: j['location_name'] as String?,
      locationAddress: j['location_address'] as String?,
      quotedText: j['quoted_text'] as String?,
      deletedAt: DateTime.tryParse(j['deleted_at'] as String? ?? ''),
      editedAt: DateTime.tryParse(j['edited_at'] as String? ?? ''),
      canEdit: j['can_edit'] == true,
      canDelete: j['can_delete'] == true,
      canRetry: j['can_retry'] == true,
      sendError: j['send_error'] as String?,
      pollOptions: (j['poll_options'] as List? ?? const []).cast<String>(),
      actionState:
          (j['action_state'] as Map<String, dynamic>?)?['state'] as String?,
    );
  }

  /// Отправка файла (изображение/аудио/документ) через multipart.
  Future<ChatMessage> sendFile(
      {required int conversationId,
      required String filePath,
      String caption = '',
      bool voice = false}) async {
    try {
      final form = FormData.fromMap({
        'file': await MultipartFile.fromFile(filePath,
            contentType: MediaType.parse(
                lookupMimeType(filePath) ?? 'application/octet-stream')),
        if (caption.isNotEmpty) 'caption': caption,
        if (voice) 'voice': 'true',
      });
      final r = await _dio.post<dynamic>(
        '/api/v1/conversations/$conversationId/messages',
        data: form,
        options: Options(
            headers: {'Idempotency-Key': _uuid.v4()},
            contentType: 'multipart/form-data'),
      );
      _emit();
      return _msgFromJson(r.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  /// Отправка файла из памяти (в браузере запись возвращается как Blob).
  Future<ChatMessage> sendFileBytes(
      {required int conversationId,
      required Uint8List bytes,
      required String fileName,
      required String contentType,
      String caption = '',
      bool voice = false}) async {
    try {
      final form = FormData.fromMap({
        'file': MultipartFile.fromBytes(bytes,
            filename: fileName, contentType: MediaType.parse(contentType)),
        if (caption.isNotEmpty) 'caption': caption,
        if (voice) 'voice': 'true',
      });
      final r = await _dio.post<dynamic>(
        '/api/v1/conversations/$conversationId/messages',
        data: form,
        options: Options(
            headers: {'Idempotency-Key': _uuid.v4()},
            contentType: 'multipart/form-data'),
      );
      _emit();
      return _msgFromJson(r.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  /// Отправка геолокации.
  Future<ChatMessage> sendLocationMessage({
    required int conversationId,
    required double latitude,
    required double longitude,
    String name = '',
  }) async {
    try {
      final r = await _dio.post<dynamic>(
        '/api/v1/conversations/$conversationId/messages',
        data: {
          'latitude': latitude,
          'longitude': longitude,
          if (name.isNotEmpty) 'location_name': name,
          'client_message_id': _uuid.v4(),
        },
        options: _idem(),
      );
      _emit();
      return _msgFromJson(r.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  /// Загрузка фото к заказу.
  Future<OrderAttachment> uploadOrderAttachment(
      {required int orderId,
      required String filePath,
      String kind = 'photo'}) async {
    try {
      final form = FormData.fromMap({
        'file': await MultipartFile.fromFile(filePath),
        'kind': kind,
      });
      final r = await _dio.post<dynamic>(
        '/api/v1/orders/$orderId/attachments',
        data: form,
        options: Options(contentType: 'multipart/form-data'),
      );
      return OrderAttachment.fromJson(r.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  /// Список вложений заказа.
  Future<List<OrderAttachment>> orderAttachments(int orderId,
      {String? kind}) async {
    try {
      final r = await _dio.get<dynamic>(
        '/api/v1/orders/$orderId/attachments',
        queryParameters: {if (kind != null) 'kind': kind},
      );
      final list =
          ((r.data as Map<String, dynamic>)['results'] as List? ?? const [])
              .cast<Map<String, dynamic>>();
      return list.map(OrderAttachment.fromJson).toList();
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }

  /// Submit заказа с отчётом.
  Future<Order> submitWithReport(
      {required int orderId, required List<int> reportIds}) async {
    return _run(
      () => _dio.post<dynamic>(
        '/api/v1/orders/$orderId/submit',
        data: {'report_ids': reportIds},
        options: _idem(),
      ),
      (data) {
        _emit();
        return Order.fromJson(data);
      },
    );
  }

  @override
  Future<ChatMessage> sendMessage(
      {required int conversationId,
      required String text,
      int? quotedMessageId}) async {
    try {
      final r = await _dio.post<dynamic>(
        '/api/v1/conversations/$conversationId/messages',
        data: {
          'text': text,
          'client_message_id': _uuid.v4(),
          if (quotedMessageId != null) 'quoted_message_id': quotedMessageId
        },
        options: _idem(),
      );
      _emit();
      return _msgFromJson(r.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _asProblem(e);
    }
  }
}
