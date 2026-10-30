/// Единый формат ошибки бэкенда: application/problem+json (docs/architecture/04-api-conventions.md §4.2).
class Problem implements Exception {
  const Problem({
    required this.code,
    required this.status,
    required this.title,
    this.detail,
    this.errors,
    this.meta,
  });

  factory Problem.fromJson(Map<String, dynamic> json) {
    final rawErrors = json['errors'] as Map<String, dynamic>?;
    return Problem(
      code: (json['code'] as String?) ?? 'internal_error',
      status: (json['status'] as num?)?.toInt() ?? 0,
      title: (json['title'] as String?) ?? 'Ошибка',
      detail: json['detail'] as String?,
      errors: rawErrors?.map(
        (field, value) => MapEntry(
          field,
          (value as List<dynamic>)
              .cast<Map<String, dynamic>>()
              .map((e) => FieldError(
                  code: e['code'] as String, message: e['message'] as String))
              .toList(),
        ),
      ),
      meta: json['meta'] as Map<String, dynamic>?,
    );
  }

  factory Problem.local(
          {required String code,
          required String title,
          int status = 0,
          String? detail}) =>
      Problem(code: code, status: status, title: title, detail: detail);

  final String code;
  final int status;
  final String title;
  final String? detail;
  final Map<String, List<FieldError>>? errors;
  final Map<String, dynamic>? meta;

  String get userMessage {
    final explanation = detail?.trim();
    if (explanation != null && explanation.isNotEmpty) return explanation;
    final fieldErrors = errors;
    if (fieldErrors != null) {
      for (final messages in fieldErrors.values) {
        if (messages.isNotEmpty && messages.first.message.trim().isNotEmpty) {
          return messages.first.message;
        }
      }
    }
    return title;
  }

  bool get isConflict => status == 409;
  bool get isValidation => status == 422;

  @override
  String toString() => 'Problem(code=$code, status=$status, title=$title)';
}

class FieldError {
  const FieldError({required this.code, required this.message});
  final String code;
  final String message;
}

class NetworkProblem extends Problem {
  const NetworkProblem({String? message})
      : super(
            code: 'network_error',
            status: 0,
            title: 'Нет соединения',
            detail: message);
}
