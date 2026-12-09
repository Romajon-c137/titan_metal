import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:custom_messenger/core/data/backend.dart';
import 'package:custom_messenger/core/errors/problem.dart';
import 'package:custom_messenger/core/models/models.dart';

/// In-memory реализация всех правил из docs/architecture/03-orders.md.
/// Задача одна: приложение должно полноценно работать без backend.
class FakeBackend implements Backend {
  @override
  void invalidateCache([String prefix = '']) {}

  @override
  Future<List<CallRecord>> calls(
          {String? query,
          String? direction,
          String? status,
          DateTime? from,
          DateTime? to}) async =>
      const [];

  @override
  Future<String> callRecordingUrl(int callId) async =>
      throw UnsupportedError('Use call recording test fixture');

  @override
  Future<WhatsAppCheckResult> checkWhatsApp(String phone) async =>
      WhatsAppCheckResult(
          phone: phone, availability: WhatsAppAvailability.available);

  @override
  Future<ChatCallPlan> chatCallTarget(int conversationId) async =>
      throw UnsupportedError('Use call test fixture');

  @override
  Future<void> startChatCall(int conversationId) async =>
      throw UnsupportedError('Use call test fixture');

  @override
  Future<Contact> createContact(
          {required String displayName,
          required String phone,
          String note = '',
          bool createWhatsappChat = false}) async =>
      throw UnsupportedError('Use contact creation test fixture');

  @override
  Future<Map<String, dynamic>> administrationRead(String path) async =>
      throw UnsupportedError('Use administration test fixture');
  @override
  Future<Map<String, dynamic>> administrationWrite(
          String path, Map<String, dynamic> fields,
          {bool create = false}) async =>
      throw UnsupportedError('Use administration test fixture');

  @override
  Future<OrderAttachment> uploadOrderAttachment(
          {required int orderId,
          required String filePath,
          Uint8List? bytes,
          String? fileName,
          String kind = 'photo'}) async =>
      throw UnsupportedError('Use a photo test fixture');

  @override
  Future<ChatMessage?> latestChatLocation(int conversationId) async {
    final list = (await messagesFor(conversationId))
        .where(
            (m) => m.isLocation && m.direction == 'in' && m.deletedAt == null)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list.isEmpty ? null : list.first;
  }

  @override
  Future<Contact> getContact(int id) async =>
      _contacts.firstWhere((c) => c.id == id);
  @override
  Future<Contact> contactFromChat(int conversationId) async => getContact(
      _conversations.firstWhere((c) => c.id == conversationId).contactId!);
  @override
  Future<Contact> saveContact(
      {required int id,
      required String displayName,
      String note = '',
      String? phone}) async {
    final old = await getContact(id);
    final updated = Contact(
        id: id,
        displayName: displayName,
        note: note,
        phones: phone == null
            ? old.phones
            : [
                ContactPhone(
                    e164: phone,
                    isPrimary: true,
                    hasWhatsappChat: old.conversationId != null)
              ],
        createdAt: old.createdAt);
    _contacts[_contacts.indexWhere((c) => c.id == id)] = updated;
    _emit();
    return updated;
  }

  FakeBackend() {
    _seed();
  }

  // ---------- users ----------
  final List<_User> _users = [];
  int _userSeq = 1;
  final _rand = Random();

  // ---------- domain data ----------
  final List<District> _districts = [];
  final List<Contact> _contacts = [];
  int _contactSeq = 1;
  final List<Order> _orders = [];
  int _orderSeq = 1;
  int _orderNumber = 1050;
  final List<_Transition> _transitions = [];
  int _transitionSeq = 1;
  final List<OrderRequest> _requests = [];
  int _requestSeq = 1;
  final List<Conversation> _conversations = [];
  final Map<int, List<ChatMessage>> _messages = {};

  // ---------- auth state ----------
  int? _currentUserId;
  final Map<String, _OtpChallenge> _otps = {};
  final Map<String, ({int userId, String deviceId})> _pwdSetupTokens = {};
  final Map<String, bool> _trustedDevices = {}; // key = "$userId:$deviceId"

  final StreamController<void> _bus = StreamController.broadcast();
  Stream<void> get changes => _bus.stream;
  void _emit() => _bus.add(null);

  // ---------- seed ----------
  void _seed() {
    _districts.addAll(const [
      District(id: 1, name: 'Ош'),
      District(id: 2, name: 'Манас'),
      District(id: 3, name: 'Ноокат'),
      District(id: 4, name: 'Пуш'),
    ]);
    final admin = _addUser(
        fullName: 'Айнура Рахимова',
        phone: '+996700000001',
        role: Role.admin,
        password: 'admin1234');
    final e1 = _addUser(
        fullName: 'Мирлан Асанов',
        phone: '+996700000002',
        role: Role.employee,
        password: 'employee1');
    final e2 = _addUser(
        fullName: 'Азамат Токтоев',
        phone: '+996700000003',
        role: Role.employee,
        password: 'employee2');
    _trustedDevices['${admin.id}:demo-device'] = true;
    _trustedDevices['${e1.id}:demo-device'] = true;
    _trustedDevices['${e2.id}:demo-device'] = true;

    _contacts.addAll([
      Contact(
        id: _contactSeq++,
        displayName: 'Алексей Миронов',
        phones: const [
          ContactPhone(
              e164: '+996555430820', isPrimary: true, hasWhatsappChat: true)
        ],
        createdAt: DateTime.now().subtract(const Duration(days: 12)),
      ),
      Contact(
        id: _contactSeq++,
        displayName: 'Алина Ким',
        phones: const [
          ContactPhone(
              e164: '+996700120884', isPrimary: true, hasWhatsappChat: true)
        ],
        createdAt: DateTime.now().subtract(const Duration(days: 8)),
      ),
      Contact(
        id: _contactSeq++,
        displayName: 'Мария Ли',
        phones: const [
          ContactPhone(
              e164: '+996777230144', isPrimary: true, hasWhatsappChat: true)
        ],
        createdAt: DateTime.now().subtract(const Duration(days: 2)),
      ),
    ]);

    // Пара новых заказов и один в работе — чтобы список из макета сразу выглядел живым.
    _createSeedOrder(
      admin: admin,
      title: 'Ремонт кондиционера',
      description: 'Не работает охлаждение, проверить фреон.',
      districtId: 1,
      address: 'мкр. Тунгуч, 42, кв. 14',
      contactId: _contacts[0].id,
      totalAmount: 4500,
      advanceAmount: 1000,
      employeeAmount: 2500,
    );
    _createSeedOrder(
      admin: admin,
      title: 'Установка водонагревателя',
      description: 'Купили Ariston 80 л, нужен монтаж.',
      districtId: 2,
      address: 'ул. Айни, 7',
      contactId: _contacts[1].id,
      totalAmount: 6000,
      advanceAmount: 2000,
      employeeAmount: 3500,
    );
    final o3 = _createSeedOrder(
      admin: admin,
      title: 'Диагностика стиральной машины',
      description: 'Не отжимает.',
      districtId: 3,
      address: 'ул. Гагарина, 118',
      contactId: _contacts[2].id,
      totalAmount: 1500,
      advanceAmount: 0,
      employeeAmount: 900,
    );
    // Один заказ уже у сотрудника.
    _mutateOrder(
        o3.id,
        (o) => o.copyWith(
              status: OrderStatus.inProgress,
              assigneeId: e1.id,
              takenAt: DateTime.now().subtract(const Duration(hours: 2)),
              version: o.version + 1,
            ));

    // Диалоги
    for (final c in _contacts) {
      final id = c.id;
      _conversations.add(Conversation(
        id: id,
        title: c.displayName,
        lastMessagePreview: 'Здравствуйте! Когда приедете?',
        lastMessageAt: DateTime.now().subtract(Duration(minutes: id * 15)),
        unreadCount: id == 1 ? 2 : 0,
        contactId: id,
      ));
      _messages[id] = [
        ChatMessage(
          id: id * 100 + 1,
          text: 'Добрый день, оставил заявку на сайте.',
          direction: 'in',
          createdAt: DateTime.now().subtract(const Duration(hours: 3)),
          status: 'received',
          senderName: c.displayName,
        ),
        ChatMessage(
          id: id * 100 + 2,
          text: 'Здравствуйте! Скоро свяжется наш мастер.',
          direction: 'out',
          createdAt:
              DateTime.now().subtract(const Duration(hours: 2, minutes: 55)),
          status: 'read',
        ),
        ChatMessage(
          id: id * 100 + 3,
          text: 'Спасибо. Ждём.',
          direction: 'in',
          createdAt: DateTime.now().subtract(const Duration(minutes: 30)),
          status: 'received',
          senderName: c.displayName,
        ),
      ];
    }
  }

  _User _addUser(
      {required String fullName,
      required String phone,
      required Role role,
      String? password}) {
    final u = _User(
      id: _userSeq++,
      fullName: fullName,
      phone: phone,
      role: role,
      passwordHash: password == null ? null : _hash(password),
    );
    _users.add(u);
    return u;
  }

  Order _createSeedOrder({
    required _User admin,
    required String title,
    required String description,
    required int districtId,
    required String address,
    required int contactId,
    int? conversationId,
    required int totalAmount,
    required int advanceAmount,
    required int employeeAmount,
  }) {
    final order = Order(
      id: _orderSeq++,
      number: ++_orderNumber,
      status: OrderStatus.newOrder,
      access: OrderAccess.full,
      title: title,
      district: _districts.firstWhere((d) => d.id == districtId),
      version: 1,
      createdAt: DateTime.now().subtract(Duration(hours: 24 - _orderSeq)),
      allowedActions: const [],
      description: description,
      address: address,
      contact: _contactBriefById(contactId),
      conversationId: contactId,
      assignee: null,
      createdBy: UserBrief(id: admin.id, fullName: admin.fullName),
      updatedAt: DateTime.now(),
      takenAt: null,
      submittedAt: null,
      completedAt: null,
      cancelledAt: null,
      lastReturnReason: null,
      isExtra: false,
      pendingRequestKinds: const [],
      totalAmount: totalAmount,
      advanceAmount: advanceAmount,
      employeeAmount: employeeAmount,
    );
    _orders.add(order);
    _transitions.add(_Transition(
      id: _transitionSeq++,
      orderId: order.id,
      action: 'create',
      fromStatus: null,
      toStatus: OrderStatus.newOrder,
      actorId: admin.id,
      comment: '',
      createdAt: order.createdAt,
    ));
    return order;
  }

  // ---------- auth ----------

  ({String access, String refresh, Me user}) _issueTokens(_User u) {
    _currentUserId = u.id;
    _trustedDevices['${u.id}:demo-device'] = true;
    return (
      access: 'fake-access-${u.id}',
      refresh: 'fake-refresh-${u.id}',
      user: _me(u),
    );
  }

  Me _me(_User u) => Me(
        id: u.id,
        fullName: u.fullName,
        phone: u.phone,
        role: u.role,
        organization: const Organization(
            id: 1, name: 'Custom Messenger Demo', timezone: 'Asia/Bishkek'),
        activeOrderIds: _orders
            .where((o) =>
                o.assignee?.id == u.id && o.status == OrderStatus.inProgress)
            .toList()
            .also((list) => list.sort((a, b) => (a.isExtra == true ? 1 : 0)
                .compareTo(b.isExtra == true ? 1 : 0)))
            .map((o) => o.id)
            .toList(),
      );

  Future<Object> login(
      {required String phone,
      required String password,
      required String deviceId}) async {
    await _delay();
    final u = _users.firstWhere(
      (u) => u.phone == _normalize(phone),
      orElse: () => throw Problem.local(
          code: 'invalid_credentials',
          title: 'Неверный номер или пароль',
          status: 401),
    );
    if (u.passwordHash == null) {
      throw Problem.local(
        code: 'account_not_activated',
        title: 'Аккаунт не активирован',
        detail: 'Первый вход — с кодом из WhatsApp.',
        status: 401,
      );
    }
    if (u.passwordHash != _hash(password)) {
      throw Problem.local(
          code: 'invalid_credentials',
          title: 'Неверный номер или пароль',
          status: 401);
    }
    final trusted = _trustedDevices['${u.id}:$deviceId'] ?? false;
    if (trusted) {
      final t = _issueTokens(u);
      return {
        'access': t.access,
        'refresh': t.refresh,
        'user': _userToJson(t.user)
      };
    }
    return _issueOtp(phone: u.phone, purpose: 'login', deviceId: deviceId);
  }

  Future<Map<String, dynamic>> otpRequest(
      {required String phone,
      required String purpose,
      required String deviceId}) async {
    await _delay();
    return _issueOtp(
        phone: _normalize(phone), purpose: purpose, deviceId: deviceId);
  }

  Map<String, dynamic> _issueOtp(
      {required String phone,
      required String purpose,
      required String deviceId}) {
    final u = _users.firstWhereOrNull((u) => u.phone == phone);
    // 6-значный код всегда одинаковый в демо-режиме, чтобы легко вводить: 123456.
    // Всё что нужно — показать логику. В прод-версии выдаётся через WhatsApp.
    final code = '123456';
    final challengeId = 'ch-${DateTime.now().microsecondsSinceEpoch}';
    _otps[challengeId] = _OtpChallenge(
      code: code,
      purpose: purpose,
      phone: phone,
      deviceId: deviceId,
      userId: u?.id,
      expiresAt: DateTime.now().add(const Duration(minutes: 5)),
    );
    return {
      'challenge_id': challengeId,
      'channel': 'whatsapp',
      'expires_at':
          DateTime.now().add(const Duration(minutes: 5)).toIso8601String(),
      'resend_available_at':
          DateTime.now().add(const Duration(seconds: 60)).toIso8601String(),
      // отладочная подсказка — в fake-режиме код выводим прямо в ответе
      'debug_code': code,
    };
  }

  Future<Map<String, dynamic>> otpVerify(
      {required String challengeId, required String code}) async {
    await _delay();
    final ch = _otps[challengeId];
    if (ch == null || ch.expiresAt.isBefore(DateTime.now())) {
      throw Problem.local(
          code: 'otp_expired', title: 'Код просрочен', status: 410);
    }
    if (ch.code != code) {
      ch.attempts++;
      if (ch.attempts >= 5) {
        _otps.remove(challengeId);
        throw Problem.local(
            code: 'otp_expired', title: 'Слишком много попыток', status: 410);
      }
      throw Problem.local(
          code: 'invalid_code', title: 'Неверный код', status: 422);
    }
    _otps.remove(challengeId);
    switch (ch.purpose) {
      case 'login':
        final u = _users.firstWhere((u) => u.id == ch.userId);
        _trustedDevices['${u.id}:${ch.deviceId}'] = true;
        final t = _issueTokens(u);
        return {
          'tokens': {
            'access': t.access,
            'refresh': t.refresh,
            'user': _userToJson(t.user)
          },
          'password_setup_token': null,
        };
      case 'activate':
      case 'reset_password':
        final u = ch.userId != null
            ? _users.firstWhere((u) => u.id == ch.userId)
            : (throw Problem.local(
                code: 'invalid_credentials',
                title: 'Не найден пользователь',
                status: 401));
        final token = 'pst-${DateTime.now().microsecondsSinceEpoch}';
        _pwdSetupTokens[token] = (userId: u.id, deviceId: ch.deviceId);
        return {'tokens': null, 'password_setup_token': token};
      default:
        throw Problem.local(
            code: 'invalid_code', title: 'Неизвестная цель', status: 422);
    }
  }

  Future<Map<String, dynamic>> passwordSet(
      {required String token, required String password}) async {
    await _delay();
    final info = _pwdSetupTokens.remove(token);
    if (info == null)
      throw Problem.local(
          code: 'otp_expired', title: 'Токен просрочен', status: 410);
    final u = _users.firstWhere((u) => u.id == info.userId);
    u.passwordHash = _hash(password);
    _trustedDevices['${u.id}:${info.deviceId}'] = true;
    final t = _issueTokens(u);
    return {
      'access': t.access,
      'refresh': t.refresh,
      'user': _userToJson(t.user)
    };
  }

  Future<void> logout() async {
    await _delay();
    _currentUserId = null;
    _emit();
  }

  Me? get currentMe {
    final id = _currentUserId;
    if (id == null) return null;
    return _me(_users.firstWhere((u) => u.id == id));
  }

  _User? get _currentUser => _currentUserId == null
      ? null
      : _users.firstWhere((u) => u.id == _currentUserId);

  Me requireMe() {
    final me = currentMe;
    if (me == null)
      throw Problem.local(
          code: 'not_authenticated', title: 'Требуется вход', status: 401);
    return me;
  }

  // ---------- selectors: orders ----------

  List<Order> visibleOrders(_User user) {
    if (user.role == Role.admin) return List.of(_orders);
    return _orders
        .where((o) =>
            o.status == OrderStatus.newOrder || o.assignee?.id == user.id)
        .toList();
  }

  Order _serialize(Order o, _User viewer) {
    final accessLevel = _accessLevel(viewer, o);
    if (accessLevel == null) {
      throw Problem.local(
          code: 'not_found', title: 'Заказ не найден', status: 404);
    }
    final allowed = _allowedActions(viewer, o, accessLevel: accessLevel);
    final pending = _requests
        .where((r) => r.order.id == o.id && r.status == RequestStatus.pending)
        .where((r) => viewer.role == Role.admin || r.author.id == viewer.id)
        .map((r) => r.kind)
        .toList();
    if (accessLevel == OrderAccess.limited) {
      return o.copyWithLimited(
          allowedActions: allowed, pendingRequestKinds: pending);
    }
    // Full-доступ. Сотрудник видит из финансов только свою сумму.
    final result = o.copyWith(
        access: OrderAccess.full,
        allowedActions: allowed,
        pendingRequestKinds: pending);
    if (viewer.role == Role.employee) {
      return result.copyWithFinance(totalAmount: null, advanceAmount: null);
    }
    return result;
  }

  OrderAccess? _accessLevel(_User viewer, Order o) {
    if (viewer.role == Role.admin) return OrderAccess.full;
    if (o.status == OrderStatus.newOrder) return OrderAccess.limited;
    if (o.assignee?.id == viewer.id) return OrderAccess.full;
    return null;
  }

  List<OrderAction> _allowedActions(_User viewer, Order o,
      {required OrderAccess accessLevel}) {
    final actions = <OrderAction>[];
    final iAmAssignee = o.assignee?.id == viewer.id;
    final myActive = _orders
        .where((x) =>
            x.assignee?.id == viewer.id && x.status == OrderStatus.inProgress)
        .toList();
    if (viewer.role == Role.admin) {
      if (o.status == OrderStatus.newOrder ||
          o.status == OrderStatus.inProgress ||
          o.status == OrderStatus.review) actions.add(OrderAction.edit);
      if (o.status == OrderStatus.newOrder ||
          o.status == OrderStatus.inProgress) actions.add(OrderAction.assign);
      if (o.status == OrderStatus.inProgress) actions.add(OrderAction.unassign);
      if (o.status == OrderStatus.completed)
        actions.add(OrderAction.returnOrder);
      if (o.status == OrderStatus.review)
        actions
          ..add(OrderAction.approve)
          ..add(OrderAction.returnOrder);
      if (o.status == OrderStatus.newOrder ||
          o.status == OrderStatus.inProgress ||
          o.status == OrderStatus.review) {
        actions.add(OrderAction.cancel);
      }
    } else {
      if (o.status == OrderStatus.newOrder) {
        if (myActive.isEmpty) {
          actions.add(OrderAction.take);
        } else {
          actions.add(OrderAction.requestExtraOrder);
        }
      }
      if (iAmAssignee && o.status == OrderStatus.inProgress) {
        actions
          ..add(OrderAction.submit)
          ..add(OrderAction.requestChange)
          ..add(OrderAction.requestCancel)
          ..add(OrderAction.requestRelease);
      }
      if (iAmAssignee && o.status == OrderStatus.review) {
        actions.add(OrderAction.requestCancel);
      }
    }
    // Убираем request_* с ожидающими запросами того же вида от текущего пользователя.
    final pendingMine = _requests
        .where((r) =>
            r.order.id == o.id &&
            r.status == RequestStatus.pending &&
            r.author.id == viewer.id)
        .map((r) => r.kind)
        .toSet();
    return actions.where((a) {
      final kind = switch (a) {
        OrderAction.requestExtraOrder => RequestKind.extraOrder,
        OrderAction.requestCancel => RequestKind.cancel,
        OrderAction.requestChange => RequestKind.change,
        OrderAction.requestRelease => RequestKind.release,
        _ => null,
      };
      if (kind == null) return true;
      return !pendingMine.contains(kind);
    }).toList();
  }

  // ---------- API-facing methods ----------

  Future<List<District>> districts() async {
    await _delay();
    return List.of(_districts);
  }

  Future<List<Contact>> contacts({String? query}) async {
    await _delay();
    final u = _currentUser;
    if (u == null || u.role != Role.admin) {
      throw Problem.local(
          code: 'forbidden_role',
          title: 'Только для администратора',
          status: 403);
    }
    if (query == null || query.trim().isEmpty) return List.of(_contacts);
    final q = query.toLowerCase();
    final digits = query.replaceAll(RegExp(r'\D'), '');
    return _contacts.where((c) {
      final nameHit = c.displayName.toLowerCase().contains(q);
      final phoneHit =
          digits.length >= 3 && c.phones.any((p) => p.e164.contains(digits));
      return nameHit || phoneHit;
    }).toList();
  }

  Future<List<Employee>> employees(
      {String? query, MasterGroup? workGroup}) async {
    await _delay();
    final u = _currentUser;
    if (u == null || u.role != Role.admin) {
      throw Problem.local(
          code: 'forbidden_role',
          title: 'Только для администратора',
          status: 403);
    }
    final list = _users.where((x) => x.role == Role.employee).map((x) {
      final ids = _orders
          .where((o) =>
              o.assignee?.id == x.id && o.status == OrderStatus.inProgress)
          .map((o) => o.id)
          .toList()
        ..sort((a, b) {
          final oa = _orderById(a);
          final ob = _orderById(b);
          return (oa.isExtra == true ? 1 : 0)
              .compareTo(ob.isExtra == true ? 1 : 0);
        });
      return Employee(
          id: x.id, fullName: x.fullName, phone: x.phone, activeOrderIds: ids);
    }).toList();
    list.sort((a, b) {
      final cmp = (a.isBusy ? 1 : 0).compareTo(b.isBusy ? 1 : 0);
      return cmp != 0 ? cmp : a.fullName.compareTo(b.fullName);
    });
    final grouped = workGroup == null
        ? list
        : list.where((employee) => employee.workGroup == workGroup).toList();
    if (query != null && query.trim().isNotEmpty) {
      final q = query.toLowerCase();
      return grouped
          .where((e) =>
              e.fullName.toLowerCase().contains(q) || e.phone.contains(q))
          .toList();
    }
    return grouped;
  }

  Future<List<Order>> listOrders(
      {Set<OrderStatus>? statuses,
      int? districtId,
      int? contactId,
      bool onlyMine = false}) async {
    await _delay();
    final u = _currentUser!;
    var list = visibleOrders(u);
    if (statuses != null && statuses.isNotEmpty) {
      list = list.where((o) => statuses.contains(o.status)).toList();
    }
    if (districtId != null)
      list = list.where((o) => o.district.id == districtId).toList();
    if (contactId != null)
      list = list.where((o) => o.contact?.id == contactId).toList();
    if (onlyMine) list = list.where((o) => o.assignee?.id == u.id).toList();
    list.sort((a, b) {
      final c = b.createdAt.compareTo(a.createdAt);
      return c != 0 ? c : b.id.compareTo(a.id);
    });
    return list.map((o) => _serialize(o, u)).toList();
  }

  @override
  Future<List<Order>> searchCompletedOrders(String query) async {
    await _delay();
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) {
      return listOrders(statuses: {OrderStatus.completed});
    }
    final digits = normalized.replaceAll(RegExp(r'\D'), '');
    return visibleOrders(_currentUser!).where((order) {
      if (order.status != OrderStatus.completed) return false;
      final fields = <Object?>[
        order.number,
        order.title,
        order.description,
        order.address,
        order.district.name,
        order.contact?.displayName,
        order.contact?.primaryPhone,
        order.assignee?.fullName,
        order.createdBy?.fullName,
        order.totalAmount,
        order.advanceAmount,
        order.employeeAmount,
        order.finalAmount,
        order.lastReturnReason,
        order.createdAt,
        order.updatedAt,
        order.completedAt,
      ];
      if (fields.any((value) =>
          value != null &&
          value.toString().toLowerCase().contains(normalized))) {
        return true;
      }
      return digits.length >= 3 &&
          (order.contact?.primaryPhone ?? '')
              .replaceAll(RegExp(r'\D'), '')
              .contains(digits);
    }).toList();
  }

  Future<Order> getOrder(int id) async {
    await _delay();
    final u = _currentUser!;
    final o = _orderById(id);
    return _serialize(o, u);
  }

  @override
  Future<int> ensureOrderConversation(int id) async {
    final order = await getOrder(id);
    if (order.conversationId != null) return order.conversationId!;
    final contact = order.contact;
    if (contact == null) throw StateError('contact_not_available');
    final existing = _conversations
        .where((conversation) => conversation.contactId == contact.id)
        .firstOrNull;
    if (existing != null) return existing.id;
    final conversationId = _conversations.isEmpty
        ? 1
        : _conversations.map((conversation) => conversation.id).reduce(max) + 1;
    _conversations.add(Conversation(
      id: conversationId,
      title: contact.displayName,
      phone: contact.primaryPhone ?? '',
      lastMessagePreview: '',
      lastMessageAt: null,
      unreadCount: 0,
      contactId: contact.id,
    ));
    _messages[conversationId] = [];
    return conversationId;
  }

  Future<OrderCounts> orderCounts() async {
    await _delay();
    final u = _currentUser!;
    final list = visibleOrders(u);
    int count(OrderStatus s) => list.where((o) => o.status == s).length;
    return OrderCounts(
      newCount: count(OrderStatus.newOrder),
      inProgress: count(OrderStatus.inProgress),
      review: count(OrderStatus.review),
      completed: count(OrderStatus.completed),
      cancelled: count(OrderStatus.cancelled),
    );
  }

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
    String? lengthMeters,
  }) async {
    await _delay();
    final u = _currentUser!;
    if (u.role != Role.admin)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только admin', status: 403);
    final district = _districts.firstWhere(
      (d) => d.id == districtId,
      orElse: () => throw _validation('district_id', 'Район не найден'),
    );
    _contacts.firstWhere((c) => c.id == contactId,
        orElse: () => throw _validation('contact_id', 'Контакт не найден'));
    final now = DateTime.now();
    final order = Order(
      id: _orderSeq++,
      number: ++_orderNumber,
      status: OrderStatus.newOrder,
      access: OrderAccess.full,
      title: title.trim(),
      workGroup: workGroup,
      district: district,
      version: 1,
      createdAt: now,
      allowedActions: const [],
      description: description.trim(),
      lengthMeters: lengthMeters,
      address: address.trim(),
      contact: _contactBriefById(contactId),
      conversationId: contactId,
      assignee: null,
      createdBy: UserBrief(id: u.id, fullName: u.fullName),
      updatedAt: now,
      takenAt: null,
      submittedAt: null,
      completedAt: null,
      cancelledAt: null,
      lastReturnReason: null,
      isExtra: false,
      pendingRequestKinds: const [],
      totalAmount: totalAmount,
      advanceAmount: advanceAmount,
      employeeAmount: employeeAmount,
    );
    _orders.add(order);
    _appendTransition(order.id, 'create', null, OrderStatus.newOrder, u.id);
    _emit();
    return _serialize(order, u);
  }

  Future<Order> editOrder(
      {required int id,
      required int version,
      Map<String, dynamic> fields = const {}}) async {
    await _delay();
    final u = _currentUser!;
    if (u.role != Role.admin)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только admin', status: 403);
    final o = _orderById(id);
    if (o.version != version) {
      throw Problem.local(
        code: 'version_conflict',
        title: 'Заказ уже был изменён',
        status: 409,
        detail: 'Обновите экран и попробуйте снова.',
      );
    }
    if (o.status != OrderStatus.newOrder &&
        o.status != OrderStatus.inProgress &&
        o.status != OrderStatus.review) {
      throw Problem.local(
          code: 'invalid_transition',
          title: 'Нельзя редактировать в этом статусе',
          status: 409);
    }
    _mutateOrder(id, (order) {
      var next =
          order.copyWith(version: order.version + 1, updatedAt: DateTime.now());
      if (fields.containsKey('title'))
        next = next.copyWith(title: (fields['title'] as String).trim());
      if (fields.containsKey('work_group'))
        next = next.copyWith(
            workGroup: MasterGroupX.parse(fields['work_group'] as String?));
      if (fields.containsKey('description'))
        next = next.copyWith(
            description: (fields['description'] as String).trim());
      if (fields.containsKey('length_meters')) {
        next = next.copyWith(lengthMeters: fields['length_meters'] as String?,
            clearLengthMeters: fields['length_meters'] == null);
      }
      if (fields.containsKey('address'))
        next = next.copyWith(address: (fields['address'] as String).trim());
      if (fields.containsKey('district_id')) {
        final d = _districts.firstWhere((d) => d.id == fields['district_id']);
        next = next.copyWith(district: d);
      }
      return next;
    });
    _appendTransition(id, 'edit', o.status, o.status, u.id);
    _emit();
    return _serialize(_orderById(id), u);
  }

  Future<Order> takeOrder(int id) async {
    await _delay();
    final u = _currentUser!;
    if (u.role != Role.employee)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только сотрудник', status: 403);
    final o = _orderById(id);
    if (o.status != OrderStatus.newOrder) {
      throw Problem.local(
          code: 'order_not_available', title: 'Заказ уже взят', status: 409);
    }
    final active = _orders
        .where(
            (x) => x.assignee?.id == u.id && x.status == OrderStatus.inProgress)
        .map((x) => x.id)
        .toList();
    if (active.isNotEmpty) {
      throw Problem.local(
        code: 'employee_has_active_order',
        title: 'У вас уже есть заказ в работе',
        detail:
            'Завершите текущий заказ или отправьте запрос «Дополнительный заказ».',
        status: 409,
      );
    }
    _mutateOrder(
        id,
        (order) => order.copyWith(
              status: OrderStatus.inProgress,
              assigneeId: u.id,
              assigneeName: u.fullName,
              takenAt: DateTime.now(),
              version: order.version + 1,
              isExtra: false,
            ));
    _appendTransition(
        id, 'take', OrderStatus.newOrder, OrderStatus.inProgress, u.id);
    _expireOtherExtraRequestsFor(id);
    _emit();
    return _serialize(_orderById(id), u);
  }

  Future<Order> assignOrder(
      {required int id,
      required int assigneeId,
      bool asExtra = false,
      int? requestId}) async {
    await _delay();
    final admin = _currentUser!;
    if (!asExtra && admin.role != Role.admin)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только admin', status: 403);
    final o = _orderById(id);
    if (o.status != OrderStatus.newOrder &&
        o.status != OrderStatus.inProgress) {
      throw Problem.local(
          code: 'invalid_transition',
          title: 'Нельзя назначить в этом статусе',
          status: 409);
    }
    final target = _users.firstWhere(
      (u) => u.id == assigneeId,
      orElse: () => throw _validation('assignee_id', 'Пользователь не найден'),
    );
    if (target.role != Role.employee)
      throw _validation('assignee_id', 'Назначить можно только сотрудника');
    if (!asExtra &&
        o.status == OrderStatus.inProgress &&
        o.assignee?.id == target.id) {
      throw _validation('assignee_id', 'Этот сотрудник уже исполнитель');
    }
    final isExtra = asExtra ||
        _orders.any((x) =>
            x.assignee?.id == target.id && x.status == OrderStatus.inProgress);
    final before = o.status;
    _mutateOrder(
        id,
        (order) => order.copyWith(
              status: OrderStatus.inProgress,
              assigneeId: target.id,
              assigneeName: target.fullName,
              takenAt: DateTime.now(),
              version: order.version + 1,
              isExtra: isExtra,
            ));
    _appendTransition(id, 'assign', before, OrderStatus.inProgress, admin.id,
        requestId: requestId);
    _expireOtherExtraRequestsFor(id, exceptRequestId: requestId);
    _emit();
    return _serialize(_orderById(id), admin);
  }

  Future<Order> unassignOrder({required int id, String reason = ''}) async {
    await _delay();
    final u = _currentUser!;
    if (u.role != Role.admin)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только admin', status: 403);
    final o = _orderById(id);
    if (o.status != OrderStatus.inProgress) {
      throw Problem.local(
          code: 'invalid_transition',
          title: 'Нельзя снять с этого статуса',
          status: 409);
    }
    _mutateOrder(
        id,
        (order) => order.copyWith(
              status: OrderStatus.newOrder,
              assigneeId: null,
              takenAt: null,
              isExtra: false,
              lastReturnReason: reason,
              version: order.version + 1,
            ));
    _appendTransition(
        id, 'unassign', OrderStatus.inProgress, OrderStatus.newOrder, u.id,
        comment: reason);
    _expirePendingFor(id);
    _emit();
    return _serialize(_orderById(id), u);
  }

  Future<Order> submitOrder({required int id, String comment = ''}) async {
    await _delay();
    final u = _currentUser!;
    final o = _orderById(id);
    if (o.assignee?.id != u.id)
      throw Problem.local(
          code: 'not_assignee', title: 'Только исполнитель', status: 403);
    if (o.status != OrderStatus.inProgress)
      throw Problem.local(
          code: 'invalid_transition', title: 'Нельзя отправить', status: 409);
    _mutateOrder(
        id,
        (order) => order.copyWith(
            status: OrderStatus.review,
            submittedAt: DateTime.now(),
            version: order.version + 1));
    _appendTransition(
        id, 'submit', OrderStatus.inProgress, OrderStatus.review, u.id,
        comment: comment);
    _emit();
    return _serialize(_orderById(id), u);
  }

  Future<Order> approveOrder(
      {required int id, required int finalAmount, String comment = ''}) async {
    await _delay();
    final u = _currentUser!;
    if (u.role != Role.admin)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только admin', status: 403);
    final o = _orderById(id);
    if (o.status != OrderStatus.review)
      throw Problem.local(
          code: 'invalid_transition', title: 'Нельзя одобрить', status: 409);
    _mutateOrder(
        id,
        (order) => order.copyWith(
            status: OrderStatus.completed,
            finalAmount: finalAmount,
            completedAt: DateTime.now(),
            version: order.version + 1));
    _appendTransition(
        id, 'approve', OrderStatus.review, OrderStatus.completed, u.id,
        comment: comment);
    _expirePendingFor(id);
    _emit();
    return _serialize(_orderById(id), u);
  }

  Future<Order> returnOrder(
      {required int id, required String reason, required bool toPool}) async {
    await _delay();
    final u = _currentUser!;
    if (u.role != Role.admin)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только admin', status: 403);
    final o = _orderById(id);
    if (o.status == OrderStatus.completed) {
      _mutateOrder(
          id,
          (order) => order.copyWith(
              status: OrderStatus.review,
              clearCompletion: true,
              lastReturnReason: reason,
              version: order.version + 1));
      _emit();
      return _serialize(_orderById(id), u);
    }
    if (o.status != OrderStatus.review)
      throw Problem.local(
          code: 'invalid_transition', title: 'Нельзя вернуть', status: 409);
    if (!toPool) {
      final busy = _orders.any((x) =>
          x.id != id &&
          x.assignee?.id == o.assignee?.id &&
          x.status == OrderStatus.inProgress &&
          x.isExtra != true);
      if (busy && o.isExtra != true) {
        throw Problem.local(
          code: 'assignee_busy',
          title: 'Исполнитель занят',
          detail: 'Верните заказ в общий список.',
          status: 409,
        );
      }
      _mutateOrder(
          id,
          (order) => order.copyWith(
                status: OrderStatus.inProgress,
                submittedAt: null,
                lastReturnReason: reason,
                version: order.version + 1,
              ));
      _appendTransition(
          id, 'return', OrderStatus.review, OrderStatus.inProgress, u.id,
          comment: reason);
    } else {
      _mutateOrder(
          id,
          (order) => order.copyWith(
                status: OrderStatus.newOrder,
                assigneeId: null,
                takenAt: null,
                submittedAt: null,
                isExtra: false,
                lastReturnReason: reason,
                version: order.version + 1,
              ));
      _appendTransition(
          id, 'return', OrderStatus.review, OrderStatus.newOrder, u.id,
          comment: reason);
      _expirePendingFor(id);
    }
    _emit();
    return _serialize(_orderById(id), u);
  }

  Future<Order> cancelOrder({required int id, required String reason}) async {
    await _delay();
    final u = _currentUser!;
    if (u.role != Role.admin)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только admin', status: 403);
    final o = _orderById(id);
    if (o.status == OrderStatus.completed ||
        o.status == OrderStatus.cancelled) {
      throw Problem.local(
          code: 'invalid_transition', title: 'Уже завершён', status: 409);
    }
    _mutateOrder(
        id,
        (order) => order.copyWith(
            status: OrderStatus.cancelled,
            cancelledAt: DateTime.now(),
            version: order.version + 1));
    _appendTransition(id, 'cancel', o.status, OrderStatus.cancelled, u.id,
        comment: reason);
    _expirePendingFor(id);
    _emit();
    return _serialize(_orderById(id), u);
  }

  // ---------- requests ----------

  Future<List<OrderRequest>> listRequests(
      {Set<RequestStatus>? statuses, Set<RequestKind>? kinds}) async {
    await _delay();
    final u = _currentUser!;
    var list = _requests
        .where((r) => u.role == Role.admin || r.author.id == u.id)
        .toList();
    if (statuses != null && statuses.isNotEmpty)
      list = list.where((r) => statuses.contains(r.status)).toList();
    if (kinds != null && kinds.isNotEmpty)
      list = list.where((r) => kinds.contains(r.kind)).toList();
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list.map((r) => _fillActions(r, u)).toList();
  }

  Future<OrderRequest> getRequest(int id) async {
    await _delay();
    final u = _currentUser!;
    final r = _requests.firstWhere(
      (r) => r.id == id && (u.role == Role.admin || r.author.id == u.id),
      orElse: () => throw Problem.local(
          code: 'not_found', title: 'Запрос не найден', status: 404),
    );
    return _fillActions(r, u);
  }

  Future<int> pendingRequestCount() async {
    await _delay();
    final u = _currentUser!;
    return _requests
        .where((r) =>
            r.status == RequestStatus.pending &&
            (u.role == Role.admin || r.author.id == u.id))
        .length;
  }

  Future<OrderRequest> createRequest({
    required int orderId,
    required RequestKind kind,
    required String comment,
    Map<String, dynamic>? changes,
  }) async {
    await _delay();
    final u = _currentUser!;
    if (u.role != Role.employee)
      throw Problem.local(
          code: 'forbidden_role',
          title: 'Запросы отправляют сотрудники',
          status: 403);
    final order = _orderById(orderId);

    switch (kind) {
      case RequestKind.extraOrder:
        if (order.status != OrderStatus.newOrder) {
          throw Problem.local(
              code: 'invalid_transition',
              title: 'Только для новых заказов',
              status: 409);
        }
        final hasActive = _orders.any((x) =>
            x.assignee?.id == u.id && x.status == OrderStatus.inProgress);
        if (!hasActive) {
          throw Problem.local(
            code: 'invalid_transition',
            title: 'Возьмите заказ обычным способом',
            detail:
                'Дополнительный заказ — только когда у вас уже есть активный.',
            status: 409,
          );
        }
      case RequestKind.cancel:
      case RequestKind.change:
      case RequestKind.release:
        if (order.assignee?.id != u.id)
          throw Problem.local(
              code: 'not_assignee', title: 'Только исполнитель', status: 403);
        if (kind == RequestKind.release &&
            order.status != OrderStatus.inProgress) {
          throw Problem.local(
              code: 'invalid_transition',
              title: 'Только для заказа в работе',
              status: 409);
        }
        if (kind == RequestKind.change &&
            order.status != OrderStatus.inProgress) {
          throw Problem.local(
              code: 'invalid_transition',
              title: 'Только для заказа в работе',
              status: 409);
        }
        if (kind == RequestKind.cancel &&
            order.status != OrderStatus.inProgress &&
            order.status != OrderStatus.review) {
          throw Problem.local(
              code: 'invalid_transition',
              title: 'Только для заказа в работе или на проверке',
              status: 409);
        }
    }

    final existing = _requests.any((r) =>
        r.order.id == orderId &&
        r.kind == kind &&
        r.author.id == u.id &&
        r.status == RequestStatus.pending);
    if (existing) {
      throw Problem.local(
          code: 'request_already_pending',
          title: 'Такой запрос уже отправлен',
          status: 409);
    }

    Map<String, ({dynamic from, dynamic to})>? changesMap;
    if (kind == RequestKind.change) {
      if (changes == null || changes.isEmpty)
        throw _validation('changes', 'Укажите изменения');
      changesMap = {};
      changes.forEach((key, value) {
        final from = switch (key) {
          'title' => order.title,
          'description' => order.description,
          'address' => order.address,
          'district_id' => order.district.id,
          _ => null,
        };
        changesMap![key] = (from: from, to: value);
      });
    }

    final req = OrderRequest(
      id: _requestSeq++,
      kind: kind,
      status: RequestStatus.pending,
      order: OrderRef(
          id: order.id,
          number: order.number,
          title: order.title,
          status: order.status),
      author: UserBrief(id: u.id, fullName: u.fullName),
      comment: comment.trim(),
      changes: changesMap,
      resolvedBy: null,
      resolutionComment: '',
      resolvedAt: null,
      createdAt: DateTime.now(),
      allowedActions: const [],
    );
    _requests.add(req);
    _emit();
    return _fillActions(req, u);
  }

  Future<OrderRequest> approveRequest(int id,
      {String comment = '', String? cancelAction}) async {
    await _delay();
    final admin = _currentUser!;
    if (admin.role != Role.admin)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только admin', status: 403);
    final idx = _requests.indexWhere((r) => r.id == id);
    if (idx < 0)
      throw Problem.local(
          code: 'not_found', title: 'Запрос не найден', status: 404);
    final req = _requests[idx];
    if (req.status != RequestStatus.pending)
      throw Problem.local(
          code: 'request_not_pending',
          title: 'Решение уже принято',
          status: 409);
    final order = _orderById(req.order.id);
    try {
      switch (req.kind) {
        case RequestKind.cancel:
          if (cancelAction == 'delete') {
            await cancelOrder(
                id: order.id,
                reason: 'Отмена по запросу №${req.id}: ${req.comment}');
          } else if (cancelAction == 'move_to_new') {
            await unassignOrder(
                id: order.id,
                reason: 'Возврат по запросу №${req.id}: ${req.comment}');
          } else {
            throw _validation(
                'cancel_action', 'Выберите: удалить заказ или вернуть в новые');
          }
        case RequestKind.release:
          await unassignOrder(
              id: order.id,
              reason: 'Снятие по запросу №${req.id}: ${req.comment}');
        case RequestKind.change:
          if (order.status != OrderStatus.inProgress) throw _notApplicable();
          await editOrder(
              id: order.id,
              version: order.version,
              fields:
                  req.changes?.map((k, v) => MapEntry(k, v.to)) ?? const {});
        case RequestKind.extraOrder:
          if (order.status != OrderStatus.newOrder) throw _notApplicable();
          final hasActive = _orders.any((x) =>
              x.assignee?.id == req.author.id &&
              x.status == OrderStatus.inProgress);
          await assignOrder(
              id: order.id,
              assigneeId: req.author.id,
              asExtra: hasActive,
              requestId: req.id);
      }
    } on Problem catch (e) {
      if (e.code == 'invalid_transition' ||
          e.code == 'assignee_busy' ||
          e.code == 'employee_has_active_order') {
        throw Problem.local(
          code: 'request_not_applicable',
          title: 'Запрос сейчас нельзя одобрить',
          detail: e.detail ?? e.title,
          status: 409,
        );
      }
      rethrow;
    }
    _requests[idx] = req.copy(
      status: RequestStatus.approved,
      resolvedBy: UserBrief(id: admin.id, fullName: admin.fullName),
      resolvedAt: DateTime.now(),
      resolutionComment: comment.trim().isNotEmpty
          ? comment.trim()
          : switch (cancelAction) {
              'delete' => 'Заказ удалён',
              'move_to_new' => 'Заказ возвращён в «Новые»',
              _ => '',
            },
    );
    _emit();
    return _fillActions(_requests[idx], admin);
  }

  Future<OrderRequest> rejectRequest(int id, {required String reason}) async {
    await _delay();
    final admin = _currentUser!;
    if (admin.role != Role.admin)
      throw Problem.local(
          code: 'forbidden_role', title: 'Только admin', status: 403);
    final idx = _requests.indexWhere((r) => r.id == id);
    if (idx < 0)
      throw Problem.local(
          code: 'not_found', title: 'Запрос не найден', status: 404);
    if (_requests[idx].status != RequestStatus.pending) {
      throw Problem.local(
          code: 'request_not_pending',
          title: 'Решение уже принято',
          status: 409);
    }
    _requests[idx] = _requests[idx].copy(
      status: RequestStatus.rejected,
      resolvedBy: UserBrief(id: admin.id, fullName: admin.fullName),
      resolvedAt: DateTime.now(),
      resolutionComment: reason.trim(),
    );
    _emit();
    return _fillActions(_requests[idx], admin);
  }

  Future<OrderRequest> withdrawRequest(int id) async {
    await _delay();
    final u = _currentUser!;
    final idx = _requests.indexWhere((r) => r.id == id && r.author.id == u.id);
    if (idx < 0)
      throw Problem.local(
          code: 'not_found', title: 'Запрос не найден', status: 404);
    if (_requests[idx].status != RequestStatus.pending) {
      throw Problem.local(
          code: 'request_not_pending',
          title: 'Решение уже принято',
          status: 409);
    }
    _requests[idx] = _requests[idx].copy(
      status: RequestStatus.withdrawn,
      resolvedAt: DateTime.now(),
      resolutionComment: 'Отозвано автором',
    );
    _emit();
    return _fillActions(_requests[idx], u);
  }

  // ---------- chats ----------

  Future<List<Conversation>> conversations() async {
    await _delay();
    final u = _currentUser!;
    if (u.role == Role.admin) {
      final list = List.of(_conversations)
        ..sort((a, b) => (b.lastMessageAt ?? DateTime(0))
            .compareTo(a.lastMessageAt ?? DateTime(0)));
      return list;
    }

    // Сотрудник видит только чаты клиентов своих активных заказов.
    final allowedContactIds = _orders
        .where(
            (o) => o.assignee?.id == u.id && o.status == OrderStatus.inProgress)
        .map((o) => o.contact?.id)
        .whereType<int>()
        .toSet();
    return _conversations
        .where((c) =>
            c.contactId != null && allowedContactIds.contains(c.contactId))
        .toList();
  }

  @override
  Future<void> archiveConversation(int conversationId) async {
    await _delay();
    if (requireMe().role != Role.admin) {
      throw Problem.local(
          code: 'forbidden_role', title: 'Только администратор', status: 403);
    }
    _conversations.removeWhere((chat) => chat.id == conversationId);
    _emit();
  }

  Future<List<ChatMessage>> messagesFor(int conversationId) async {
    await _delay();
    return List.of(_messages[conversationId] ?? const []);
  }

  Future<ChatMessage> sendMessage(
      {required int conversationId, required String text}) async {
    await _delay();
    final u = _currentUser!;
    final msg = ChatMessage(
      id: _rand.nextInt(1 << 30),
      text: text,
      direction: 'out',
      createdAt: DateTime.now(),
      status: 'sent',
      senderName: u.fullName,
    );
    (_messages[conversationId] ??= []).add(msg);
    final idx = _conversations.indexWhere((c) => c.id == conversationId);
    if (idx >= 0) {
      final c = _conversations[idx];
      _conversations[idx] = Conversation(
        id: c.id,
        title: c.title,
        lastMessagePreview:
            text.length > 60 ? '${text.substring(0, 60)}…' : text,
        lastMessageAt: DateTime.now(),
        unreadCount: 0,
        contactId: c.contactId,
      );
    }
    _emit();
    return msg;
  }

  // ---------- helpers ----------

  Order _orderById(int id) => _orders.firstWhere(
        (o) => o.id == id,
        orElse: () => throw Problem.local(
            code: 'not_found', title: 'Заказ не найден', status: 404),
      );

  void _mutateOrder(int id, Order Function(Order) mutator) {
    final idx = _orders.indexWhere((o) => o.id == id);
    _orders[idx] = mutator(_orders[idx]);
  }

  void _appendTransition(int orderId, String action, OrderStatus? from,
      OrderStatus to, int actorId,
      {String comment = '', int? requestId}) {
    _transitions.add(_Transition(
      id: _transitionSeq++,
      orderId: orderId,
      action: action,
      fromStatus: from,
      toStatus: to,
      actorId: actorId,
      comment: comment,
      createdAt: DateTime.now(),
      requestId: requestId,
    ));
  }

  void _expirePendingFor(int orderId) {
    for (var i = 0; i < _requests.length; i++) {
      final r = _requests[i];
      if (r.order.id == orderId && r.status == RequestStatus.pending) {
        _requests[i] = r.copy(
          status: RequestStatus.expired,
          resolvedAt: DateTime.now(),
          resolutionComment: 'Автоматически: изменился статус заказа',
        );
      }
    }
  }

  void _expireOtherExtraRequestsFor(int orderId, {int? exceptRequestId}) {
    for (var i = 0; i < _requests.length; i++) {
      final r = _requests[i];
      if (r.order.id == orderId &&
          r.kind == RequestKind.extraOrder &&
          r.status == RequestStatus.pending &&
          r.id != exceptRequestId) {
        _requests[i] = r.copy(
          status: RequestStatus.expired,
          resolvedAt: DateTime.now(),
          resolutionComment: 'Заказ ушёл другому сотруднику',
        );
      }
    }
  }

  OrderRequest _fillActions(OrderRequest r, _User viewer) {
    final actions = <String>[];
    if (r.status == RequestStatus.pending) {
      if (viewer.role == Role.admin)
        actions
          ..add('approve')
          ..add('reject');
      if (r.author.id == viewer.id) actions.add('withdraw');
    }
    return r.copy(allowedActions: actions);
  }

  ContactBrief _contactBriefById(int id) {
    final c = _contacts.firstWhere((c) => c.id == id);
    return ContactBrief(
        id: c.id, displayName: c.displayName, primaryPhone: c.primaryPhone);
  }

  Problem _validation(String field, String message) => Problem(
        code: 'validation_error',
        status: 422,
        title: 'Проверьте поля формы',
        errors: {
          field: [FieldError(code: 'invalid', message: message)],
        },
      );

  Problem _notApplicable() => Problem.local(
        code: 'request_not_applicable',
        title: 'Запрос сейчас нельзя одобрить',
        detail: 'Статус заказа больше не подходит.',
        status: 409,
      );

  String _normalize(String phone) {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('996')) return '+$digits';
    if (digits.startsWith('0') && digits.length == 10)
      return '+996${digits.substring(1)}';
    return '+$digits';
  }

  String _hash(String pw) => pw.hashCode.toRadixString(16);

  Map<String, dynamic> _userToJson(Me me) => {
        'id': me.id,
        'full_name': me.fullName,
        'phone': me.phone,
        'role': me.role == Role.admin ? 'admin' : 'employee',
        'organization': {
          'id': me.organization.id,
          'name': me.organization.name,
          'timezone': me.organization.timezone
        },
        'active_order_ids': me.activeOrderIds,
      };

  Future<void> _delay() async =>
      Future<void>.delayed(const Duration(milliseconds: 220));
}

// -- private mutable rows --

class _User {
  _User(
      {required this.id,
      required this.fullName,
      required this.phone,
      required this.role,
      this.passwordHash});
  final int id;
  final String fullName;
  final String phone;
  final Role role;
  String? passwordHash;
}

class _OtpChallenge {
  _OtpChallenge({
    required this.code,
    required this.purpose,
    required this.phone,
    required this.deviceId,
    required this.userId,
    required this.expiresAt,
  });
  final String code;
  final String purpose;
  final String phone;
  final String deviceId;
  final int? userId;
  final DateTime expiresAt;
  int attempts = 0;
}

class _Transition {
  _Transition({
    required this.id,
    required this.orderId,
    required this.action,
    required this.fromStatus,
    required this.toStatus,
    required this.actorId,
    required this.comment,
    required this.createdAt,
    this.requestId,
  });
  final int id;
  final int orderId;
  final String action;
  final OrderStatus? fromStatus;
  final OrderStatus toStatus;
  final int actorId;
  final String comment;
  final DateTime createdAt;
  final int? requestId;
}

// -- extensions to work with immutable Order without cluttering models.dart --

extension OrderCopy on Order {
  Order copyWith({
    OrderStatus? status,
    OrderAccess? access,
    String? title,
    MasterGroup? workGroup,
    District? district,
    int? version,
    List<OrderAction>? allowedActions,
    String? description,
    String? address,
    ContactBrief? contact,
    int? conversationId,
    int? assigneeId,
    String? assigneeName,
    DateTime? updatedAt,
    DateTime? takenAt,
    DateTime? submittedAt,
    DateTime? completedAt,
    DateTime? cancelledAt,
    String? lastReturnReason,
    bool? isExtra,
    List<RequestKind>? pendingRequestKinds,
    int? totalAmount,
    int? advanceAmount,
    int? employeeAmount,
    int? finalAmount,
    bool clearCompletion = false,
    String? lengthMeters,
    bool clearLengthMeters = false,
  }) {
    UserBrief? nextAssignee;
    if (assigneeId == null && assigneeName == null) {
      nextAssignee = assignee;
    } else if (assigneeId == null) {
      nextAssignee = null;
    } else {
      nextAssignee = UserBrief(
          id: assigneeId, fullName: assigneeName ?? (assignee?.fullName ?? ''));
    }
    return Order(
      id: id,
      number: number,
      status: status ?? this.status,
      access: access ?? this.access,
      title: title ?? this.title,
      workGroup: workGroup ?? this.workGroup,
      district: district ?? this.district,
      version: version ?? this.version,
      createdAt: createdAt,
      allowedActions: allowedActions ?? this.allowedActions,
      description: description ?? this.description,
      lengthMeters: clearLengthMeters ? null : lengthMeters ?? this.lengthMeters,
      address: address ?? this.address,
      contact: contact ?? this.contact,
      conversationId: conversationId ?? this.conversationId,
      assignee: nextAssignee,
      createdBy: createdBy,
      updatedAt: updatedAt ?? this.updatedAt,
      takenAt: takenAt ?? this.takenAt,
      submittedAt: submittedAt ?? this.submittedAt,
      completedAt: clearCompletion ? null : completedAt ?? this.completedAt,
      cancelledAt: cancelledAt ?? this.cancelledAt,
      lastReturnReason: lastReturnReason ?? this.lastReturnReason,
      isExtra: isExtra ?? this.isExtra,
      pendingRequestKinds: pendingRequestKinds ?? this.pendingRequestKinds,
      totalAmount: totalAmount ?? this.totalAmount,
      advanceAmount: advanceAmount ?? this.advanceAmount,
      employeeAmount: employeeAmount ?? this.employeeAmount,
      finalAmount: clearCompletion ? null : finalAmount ?? this.finalAmount,
    );
  }

  Order copyWithFinance(
          {int? totalAmount, int? advanceAmount, int? employeeAmount}) =>
      Order(
        id: id,
        number: number,
        status: status,
        access: access,
        title: title,
        workGroup: workGroup,
        district: district,
        version: version,
        createdAt: createdAt,
        allowedActions: allowedActions,
        description: description,
        lengthMeters: lengthMeters,
        address: address,
        contact: contact,
        conversationId: conversationId,
        assignee: assignee,
        createdBy: createdBy,
        updatedAt: updatedAt,
        takenAt: takenAt,
        submittedAt: submittedAt,
        completedAt: completedAt,
        cancelledAt: cancelledAt,
        lastReturnReason: lastReturnReason,
        isExtra: isExtra,
        pendingRequestKinds: pendingRequestKinds,
        totalAmount: totalAmount,
        advanceAmount: advanceAmount,
        employeeAmount: employeeAmount ?? this.employeeAmount,
        finalAmount: this.finalAmount,
      );

  Order copyWithLimited(
          {required List<OrderAction> allowedActions,
          required List<RequestKind> pendingRequestKinds}) =>
      Order(
        id: id,
        number: number,
        status: status,
        access: OrderAccess.limited,
        title: title,
        workGroup: workGroup,
        district: district,
        version: version,
        createdAt: createdAt,
        allowedActions: allowedActions,
        description: null,
        address: null,
        contact: null,
        conversationId: null,
        assignee: null,
        createdBy: null,
        updatedAt: null,
        takenAt: null,
        submittedAt: null,
        completedAt: null,
        cancelledAt: null,
        lastReturnReason: null,
        isExtra: null,
        pendingRequestKinds: pendingRequestKinds,
        totalAmount: null,
        advanceAmount: null,
        employeeAmount: null,
      );
}

extension OrderRequestCopy on OrderRequest {
  OrderRequest copy({
    RequestStatus? status,
    UserBrief? resolvedBy,
    String? resolutionComment,
    DateTime? resolvedAt,
    List<String>? allowedActions,
  }) =>
      OrderRequest(
        id: id,
        kind: kind,
        status: status ?? this.status,
        order: order,
        author: author,
        comment: comment,
        changes: changes,
        resolvedBy: resolvedBy ?? this.resolvedBy,
        resolutionComment: resolutionComment ?? this.resolutionComment,
        resolvedAt: resolvedAt ?? this.resolvedAt,
        createdAt: createdAt,
        allowedActions: allowedActions ?? this.allowedActions,
      );
}

extension _ListAlso<T> on List<T> {
  List<T> also(void Function(List<T>) fn) {
    fn(this);
    return this;
  }
}

extension _IterFirstOrNull<E> on Iterable<E> {
  E? firstWhereOrNull(bool Function(E) test) {
    for (final e in this) {
      if (test(e)) return e;
    }
    return null;
  }
}

// -- Riverpod provider --

final fakeBackendProvider = Provider<FakeBackend>((ref) => FakeBackend());
