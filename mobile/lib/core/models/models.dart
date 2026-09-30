// Модели по contracts/openapi.yaml. Immutable, ручные fromJson/toJson.

// ---------- enums ----------

enum Role { admin, employee }

enum OrderStatus { newOrder, inProgress, review, completed, cancelled }

extension OrderStatusX on OrderStatus {
  String get wire => switch (this) {
        OrderStatus.newOrder => 'new',
        OrderStatus.inProgress => 'in_progress',
        OrderStatus.review => 'review',
        OrderStatus.completed => 'completed',
        OrderStatus.cancelled => 'cancelled',
      };

  String get label => switch (this) {
        OrderStatus.newOrder => 'Новый',
        OrderStatus.inProgress => 'В работе',
        OrderStatus.review => 'На проверке',
        OrderStatus.completed => 'Завершён',
        OrderStatus.cancelled => 'Отменён',
      };

  static OrderStatus parse(String s) => switch (s) {
        'new' => OrderStatus.newOrder,
        'in_progress' => OrderStatus.inProgress,
        'review' => OrderStatus.review,
        'completed' => OrderStatus.completed,
        'cancelled' => OrderStatus.cancelled,
        _ => OrderStatus.newOrder,
      };
}

enum OrderAccess { limited, full }

enum OrderAction {
  edit,
  take,
  assign,
  unassign,
  submit,
  approve,
  returnOrder,
  cancel,
  requestExtraOrder,
  requestCancel,
  requestChange,
  requestRelease,
}

extension OrderActionX on OrderAction {
  String get wire => switch (this) {
        OrderAction.edit => 'edit',
        OrderAction.take => 'take',
        OrderAction.assign => 'assign',
        OrderAction.unassign => 'unassign',
        OrderAction.submit => 'submit',
        OrderAction.approve => 'approve',
        OrderAction.returnOrder => 'return',
        OrderAction.cancel => 'cancel',
        OrderAction.requestExtraOrder => 'request_extra_order',
        OrderAction.requestCancel => 'request_cancel',
        OrderAction.requestChange => 'request_change',
        OrderAction.requestRelease => 'request_release',
      };

  String get label => switch (this) {
        OrderAction.edit => 'Изменить',
        OrderAction.take => 'Взять заказ',
        OrderAction.assign => 'Назначить',
        OrderAction.unassign => 'Снять с заказа',
        OrderAction.submit => 'Отправить на проверку',
        OrderAction.approve => 'Одобрить',
        OrderAction.returnOrder => 'Вернуть',
        OrderAction.cancel => 'Отменить заказ',
        OrderAction.requestExtraOrder => 'Запросить дополнительно',
        OrderAction.requestCancel => 'Запросить отмену',
        OrderAction.requestChange => 'Запросить изменение',
        OrderAction.requestRelease => 'Снять меня с заказа',
      };

  static OrderAction? tryParse(String s) {
    for (final a in OrderAction.values) {
      if (a.wire == s) return a;
    }
    return null;
  }
}

enum RequestKind { extraOrder, cancel, change, release }

extension RequestKindX on RequestKind {
  String get wire => switch (this) {
        RequestKind.extraOrder => 'extra_order',
        RequestKind.cancel => 'cancel',
        RequestKind.change => 'change',
        RequestKind.release => 'release',
      };

  String get label => switch (this) {
        RequestKind.extraOrder => 'Дополнительный заказ',
        RequestKind.cancel => 'Отмена заказа',
        RequestKind.change => 'Изменение заказа',
        RequestKind.release => 'Снять с заказа',
      };

  static RequestKind parse(String s) => RequestKind.values.firstWhere((k) => k.wire == s, orElse: () => RequestKind.cancel);
}

enum RequestStatus { pending, approved, rejected, withdrawn, expired }

extension RequestStatusX on RequestStatus {
  String get wire => switch (this) {
        RequestStatus.pending => 'pending',
        RequestStatus.approved => 'approved',
        RequestStatus.rejected => 'rejected',
        RequestStatus.withdrawn => 'withdrawn',
        RequestStatus.expired => 'expired',
      };
  String get label => switch (this) {
        RequestStatus.pending => 'Ожидает',
        RequestStatus.approved => 'Одобрен',
        RequestStatus.rejected => 'Отклонён',
        RequestStatus.withdrawn => 'Отозван',
        RequestStatus.expired => 'Истёк',
      };
  static RequestStatus parse(String s) => RequestStatus.values.firstWhere((k) => k.wire == s, orElse: () => RequestStatus.pending);
}

// ---------- primitives ----------

class UserBrief {
  const UserBrief({required this.id, required this.fullName});
  final int id;
  final String fullName;
  factory UserBrief.fromJson(Map<String, dynamic> j) =>
      UserBrief(id: (j['id'] as num).toInt(), fullName: j['full_name'] as String);
  Map<String, dynamic> toJson() => {'id': id, 'full_name': fullName};
}

class Organization {
  const Organization({required this.id, required this.name, required this.timezone});
  final int id;
  final String name;
  final String timezone;
  factory Organization.fromJson(Map<String, dynamic> j) => Organization(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String,
        timezone: j['timezone'] as String? ?? 'Asia/Bishkek',
      );
}

class Me {
  const Me({
    required this.id,
    required this.fullName,
    required this.phone,
    required this.role,
    required this.organization,
    required this.activeOrderIds,
  });
  final int id;
  final String fullName;
  final String phone;
  final Role role;
  final Organization organization;
  final List<int> activeOrderIds;

  factory Me.fromJson(Map<String, dynamic> j) => Me(
        id: (j['id'] as num).toInt(),
        fullName: j['full_name'] as String,
        phone: j['phone'] as String,
        role: (j['role'] as String) == 'admin' ? Role.admin : Role.employee,
        organization: Organization.fromJson(j['organization'] as Map<String, dynamic>),
        activeOrderIds: ((j['active_order_ids'] as List?) ?? const []).map((e) => (e as num).toInt()).toList(),
      );
}

class Employee {
  const Employee({required this.id, required this.fullName, required this.phone, required this.activeOrderIds});
  final int id;
  final String fullName;
  final String phone;
  final List<int> activeOrderIds;
  bool get isBusy => activeOrderIds.isNotEmpty;

  factory Employee.fromJson(Map<String, dynamic> j) => Employee(
        id: (j['id'] as num).toInt(),
        fullName: j['full_name'] as String,
        phone: j['phone'] as String,
        activeOrderIds: ((j['active_order_ids'] as List?) ?? const []).map((e) => (e as num).toInt()).toList(),
      );
}

class District {
  const District({required this.id, required this.name});
  final int id;
  final String name;
  factory District.fromJson(Map<String, dynamic> j) => District(id: (j['id'] as num).toInt(), name: j['name'] as String);
  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

class ContactPhone {
  const ContactPhone({required this.e164, required this.isPrimary, required this.hasWhatsappChat});
  final String e164;
  final bool isPrimary;
  final bool hasWhatsappChat;
  factory ContactPhone.fromJson(Map<String, dynamic> j) => ContactPhone(
        e164: j['e164'] as String,
        isPrimary: j['is_primary'] as bool? ?? false,
        hasWhatsappChat: j['has_whatsapp_chat'] as bool? ?? false,
      );
}

class Contact {
  const Contact({
    required this.id,
    required this.displayName,
    required this.phones,
    required this.createdAt,
    this.note = '',
  });
  final int id;
  final String displayName;
  final String note;
  final List<ContactPhone> phones;
  final DateTime createdAt;
  String? get primaryPhone {
    for (final p in phones) {
      if (p.isPrimary) return p.e164;
    }
    return phones.isNotEmpty ? phones.first.e164 : null;
  }
  factory Contact.fromJson(Map<String, dynamic> j) => Contact(
        id: (j['id'] as num).toInt(),
        displayName: j['display_name'] as String,
        note: j['note'] as String? ?? '',
        phones: ((j['phones'] as List?) ?? const []).cast<Map<String, dynamic>>().map(ContactPhone.fromJson).toList(),
        createdAt: DateTime.parse(j['created_at'] as String),
      );
}

class ContactBrief {
  const ContactBrief({required this.id, required this.displayName, required this.primaryPhone});
  final int id;
  final String displayName;
  final String? primaryPhone;
  factory ContactBrief.fromJson(Map<String, dynamic> j) => ContactBrief(
        id: (j['id'] as num).toInt(),
        displayName: j['display_name'] as String,
        primaryPhone: j['primary_phone'] as String?,
      );
}

// ---------- Order ----------

class Order {
  const Order({
    required this.id,
    required this.number,
    required this.status,
    required this.access,
    required this.title,
    required this.district,
    required this.version,
    required this.createdAt,
    required this.allowedActions,
    required this.description,
    required this.address,
    required this.contact,
    required this.conversationId,
    required this.assignee,
    required this.createdBy,
    required this.updatedAt,
    required this.takenAt,
    required this.submittedAt,
    required this.completedAt,
    required this.cancelledAt,
    required this.lastReturnReason,
    required this.isExtra,
    required this.pendingRequestKinds,
  });

  final int id;
  final int number;
  final OrderStatus status;
  final OrderAccess access;
  final String title;
  final District district;
  final int version;
  final DateTime createdAt;
  final List<OrderAction> allowedActions;
  // [full]
  final String? description;
  final String? address;
  final ContactBrief? contact;
  final int? conversationId;
  final UserBrief? assignee;
  final UserBrief? createdBy;
  final DateTime? updatedAt;
  final DateTime? takenAt;
  final DateTime? submittedAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;
  final String? lastReturnReason;
  final bool? isExtra;
  final List<RequestKind>? pendingRequestKinds;

  bool get isFull => access == OrderAccess.full;

  factory Order.fromJson(Map<String, dynamic> j) {
    DateTime? asDate(String key) {
      final v = j[key];
      return v is String ? DateTime.parse(v) : null;
    }
    return Order(
      id: (j['id'] as num).toInt(),
      number: (j['number'] as num).toInt(),
      status: OrderStatusX.parse(j['status'] as String),
      access: (j['access'] as String) == 'full' ? OrderAccess.full : OrderAccess.limited,
      title: j['title'] as String,
      district: District.fromJson(j['district'] as Map<String, dynamic>),
      version: (j['version'] as num).toInt(),
      createdAt: DateTime.parse(j['created_at'] as String),
      allowedActions:
          ((j['allowed_actions'] as List?) ?? const []).map((e) => OrderActionX.tryParse(e as String)).whereType<OrderAction>().toList(),
      description: j['description'] as String?,
      address: j['address'] as String?,
      contact: j['contact'] is Map<String, dynamic> ? ContactBrief.fromJson(j['contact'] as Map<String, dynamic>) : null,
      conversationId: (j['conversation_id'] as num?)?.toInt(),
      assignee: j['assignee'] is Map<String, dynamic> ? UserBrief.fromJson(j['assignee'] as Map<String, dynamic>) : null,
      createdBy: j['created_by'] is Map<String, dynamic> ? UserBrief.fromJson(j['created_by'] as Map<String, dynamic>) : null,
      updatedAt: asDate('updated_at'),
      takenAt: asDate('taken_at'),
      submittedAt: asDate('submitted_at'),
      completedAt: asDate('completed_at'),
      cancelledAt: asDate('cancelled_at'),
      lastReturnReason: j['last_return_reason'] as String?,
      isExtra: j['is_extra'] as bool?,
      pendingRequestKinds: (j['pending_request_kinds'] as List?)?.map((e) => RequestKindX.parse(e as String)).toList(),
    );
  }
}

class OrderCounts {
  const OrderCounts({
    required this.newCount,
    required this.inProgress,
    required this.review,
    required this.completed,
    required this.cancelled,
  });
  final int newCount;
  final int inProgress;
  final int review;
  final int completed;
  final int cancelled;

  int forStatus(OrderStatus s) => switch (s) {
        OrderStatus.newOrder => newCount,
        OrderStatus.inProgress => inProgress,
        OrderStatus.review => review,
        OrderStatus.completed => completed,
        OrderStatus.cancelled => cancelled,
      };

  factory OrderCounts.fromJson(Map<String, dynamic> j) => OrderCounts(
        newCount: (j['new'] as num).toInt(),
        inProgress: (j['in_progress'] as num).toInt(),
        review: (j['review'] as num).toInt(),
        completed: (j['completed'] as num).toInt(),
        cancelled: (j['cancelled'] as num).toInt(),
      );
}

class OrderTransition {
  const OrderTransition({
    required this.id,
    required this.action,
    required this.fromStatus,
    required this.toStatus,
    required this.actor,
    required this.comment,
    required this.createdAt,
  });
  final int id;
  final String action;
  final OrderStatus? fromStatus;
  final OrderStatus toStatus;
  final UserBrief actor;
  final String comment;
  final DateTime createdAt;
}

// ---------- OrderRequest ----------

class OrderRef {
  const OrderRef({required this.id, required this.number, required this.title, required this.status});
  final int id;
  final int number;
  final String title;
  final OrderStatus status;
  factory OrderRef.fromJson(Map<String, dynamic> j) => OrderRef(
        id: (j['id'] as num).toInt(),
        number: (j['number'] as num).toInt(),
        title: j['title'] as String,
        status: OrderStatusX.parse(j['status'] as String),
      );
}

class OrderRequest {
  const OrderRequest({
    required this.id,
    required this.kind,
    required this.status,
    required this.order,
    required this.author,
    required this.comment,
    required this.changes,
    required this.resolvedBy,
    required this.resolutionComment,
    required this.resolvedAt,
    required this.createdAt,
    required this.allowedActions,
  });

  final int id;
  final RequestKind kind;
  final RequestStatus status;
  final OrderRef order;
  final UserBrief author;
  final String comment;
  final Map<String, ({dynamic from, dynamic to})>? changes;
  final UserBrief? resolvedBy;
  final String resolutionComment;
  final DateTime? resolvedAt;
  final DateTime createdAt;
  final List<String> allowedActions;

  factory OrderRequest.fromJson(Map<String, dynamic> j) {
    Map<String, ({dynamic from, dynamic to})>? parseChanges(dynamic raw) {
      if (raw is! Map<String, dynamic>) return null;
      return raw.map((k, v) {
        final m = v as Map<String, dynamic>;
        return MapEntry(k, (from: m['from'], to: m['to']));
      });
    }

    return OrderRequest(
      id: (j['id'] as num).toInt(),
      kind: RequestKindX.parse(j['kind'] as String),
      status: RequestStatusX.parse(j['status'] as String),
      order: OrderRef.fromJson(j['order'] as Map<String, dynamic>),
      author: UserBrief.fromJson(j['author'] as Map<String, dynamic>),
      comment: j['comment'] as String? ?? '',
      changes: parseChanges(j['changes']),
      resolvedBy: j['resolved_by'] is Map<String, dynamic>
          ? UserBrief.fromJson(j['resolved_by'] as Map<String, dynamic>)
          : null,
      resolutionComment: j['resolution_comment'] as String? ?? '',
      resolvedAt: j['resolved_at'] is String ? DateTime.parse(j['resolved_at'] as String) : null,
      createdAt: DateTime.parse(j['created_at'] as String),
      allowedActions: ((j['allowed_actions'] as List?) ?? const []).cast<String>(),
    );
  }
}

// ---------- Chats (упрощённо, ещё не в контракте) ----------

class Conversation {
  const Conversation({
    required this.id,
    required this.title,
    required this.lastMessagePreview,
    required this.lastMessageAt,
    required this.unreadCount,
    required this.contactId,
  });
  final int id;
  final String title;
  final String lastMessagePreview;
  final DateTime? lastMessageAt;
  final int unreadCount;
  final int? contactId;
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.text,
    required this.direction, // 'in' | 'out'
    required this.createdAt,
    required this.status, // sent, delivered, read, unknown, failed
    this.senderName,
  });
  final int id;
  final String text;
  final String direction;
  final DateTime createdAt;
  final String status;
  final String? senderName;
}
