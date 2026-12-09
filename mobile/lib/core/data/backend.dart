import 'dart:async';
import 'dart:typed_data';

import '../models/models.dart';

enum WhatsAppAvailability { available, unavailable, unknown }

class WhatsAppCheckResult {
  const WhatsAppCheckResult({required this.phone, required this.availability});
  final String phone;
  final WhatsAppAvailability availability;
}

/// Единый интерфейс для fake-backend (in-memory) и HTTP-backend (реальный сервер).
/// Экраны знают только это — переключение между fake/http делает провайдер.
abstract class Backend {
  Me? get currentMe;
  Me requireMe();
  Stream<void> get changes;

  /// Удаляет только выбранную область кэша. Пустой префикс используется для
  /// явного полного обновления (например, после восстановления соединения).
  void invalidateCache([String prefix = '']);

  // ---- auth
  Future<Object> login(
      {required String phone,
      required String password,
      required String deviceId});
  Future<Map<String, dynamic>> otpRequest(
      {required String phone,
      required String purpose,
      required String deviceId});
  Future<Map<String, dynamic>> otpVerify(
      {required String challengeId, required String code});
  Future<Map<String, dynamic>> passwordSet(
      {required String token, required String password});
  Future<void> logout();

  Future<OrderAttachment> uploadOrderAttachment(
          {required int orderId,
          required String filePath,
          Uint8List? bytes,
          String? fileName,
          String kind = 'photo'}) =>
      Future.error(UnsupportedError('Photo upload is unavailable'));

  Future<Map<String, dynamic>> administrationRead(String path);
  Future<Map<String, dynamic>> administrationWrite(
      String path, Map<String, dynamic> fields,
      {bool create = false});

  // ---- refs
  Future<List<District>> districts();
  Future<List<Contact>> contacts({String? query});
  Future<Contact> createContact(
      {required String displayName,
      required String phone,
      String note = '',
      bool createWhatsappChat = false});
  Future<WhatsAppCheckResult> checkWhatsApp(String phone);
  Future<Contact> getContact(int id);
  Future<Contact> contactFromChat(int conversationId);
  Future<Contact> saveContact(
      {required int id,
      required String displayName,
      String note = '',
      String? phone});
  Future<List<Employee>> employees({String? query, MasterGroup? workGroup});

  // ---- calls
  Future<List<CallRecord>> calls({
    String? query,
    String? direction,
    String? status,
    DateTime? from,
    DateTime? to,
  });
  Future<String> callRecordingUrl(int callId);

  // ---- orders
  Future<List<Order>> listOrders(
      {Set<OrderStatus>? statuses,
      int? districtId,
      int? contactId,
      bool onlyMine = false});
  Future<List<Order>> searchCompletedOrders(String query) =>
      Future.error(UnsupportedError('Completed order search is unavailable'));
  Future<Order> getOrder(int id);
  Future<int> ensureOrderConversation(int id);
  Future<OrderCounts> orderCounts();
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
  });
  Future<Order> editOrder(
      {required int id,
      required int version,
      required Map<String, dynamic> fields});
  Future<Order> takeOrder(int id);
  Future<Order> assignOrder(
      {required int id,
      required int assigneeId,
      bool asExtra = false,
      int? requestId});
  Future<Order> unassignOrder({required int id, String reason = ''});
  Future<Order> submitOrder({required int id, String comment = ''});
  Future<Order> approveOrder(
      {required int id, required int finalAmount, String comment = ''});
  Future<Order> returnOrder(
      {required int id, required String reason, required bool toPool});
  Future<Order> cancelOrder({required int id, required String reason});

  // ---- requests
  Future<List<OrderRequest>> listRequests(
      {Set<RequestStatus>? statuses, Set<RequestKind>? kinds});
  Future<OrderRequest> getRequest(int id);
  Future<int> pendingRequestCount();
  Future<OrderRequest> createRequest({
    required int orderId,
    required RequestKind kind,
    required String comment,
    Map<String, dynamic>? changes,
  });
  Future<OrderRequest> approveRequest(int id,
      {String comment = '', String? cancelAction});
  Future<OrderRequest> rejectRequest(int id, {required String reason});
  Future<OrderRequest> withdrawRequest(int id);

  // ---- chats
  Future<List<Conversation>> conversations();
  Future<void> archiveConversation(int conversationId);
  Future<ChatCallPlan> chatCallTarget(int conversationId);
  Future<void> startChatCall(int conversationId);
  Future<ChatMessage?> latestChatLocation(int conversationId);
  Future<List<ChatMessage>> messagesFor(int conversationId);
  Future<ChatMessage> sendMessage(
      {required int conversationId, required String text});
}
