/// Every failed call throws a [BillstratoException]. Branch on [code], never on the message:
///
/// ```dart
/// try {
///   await billstrato.customers.consumeCredits('user_42', 'coins', 5, idempotencyKey: 'render-8812');
/// } on BillstratoException catch (e) {
///   if (e.code == 'insufficient_credits') showTopUp();
/// }
/// ```
class BillstratoException implements Exception {
  /// Stable machine code without the `billstrato.` prefix, e.g. `insufficient_credits`.
  final String code;

  /// The code exactly as the API sent it.
  final String rawCode;

  /// HTTP status, 0 for network errors and timeouts.
  final int status;

  final String message;

  /// Per-field validation messages for 400 answers.
  final Map<String, List<String>>? fieldErrors;

  /// The id of the request in Billstrato's logs.
  final String? requestId;

  /// Seconds the API asked to wait (429).
  final double? retryAfter;

  BillstratoException(this.message, {required this.status, String? code, this.fieldErrors, this.requestId, this.retryAfter})
      : rawCode = code ?? 'unknown',
        code = (code ?? 'unknown').replaceFirst(RegExp(r'^billstrato\.'), '');

  /// 400: a parameter is missing or wrong.
  bool get isInvalidRequest => status == 400 || status == 422;

  /// 401: the key or customer token is missing, wrong or expired.
  bool get isAuthentication => status == 401;

  /// 402: not enough credits, or the workspace needs a payment method for production.
  bool get isPaymentRequired => status == 402;

  /// 403: not allowed for this key or customer.
  bool get isPermission => status == 403;

  /// 404: not found in this project and environment.
  bool get isNotFound => status == 404;

  /// 409: conflicts with the current state, e.g. `already_subscribed` or `entitlement_required_to_buy`.
  bool get isConflict => status == 409;

  /// 429: too many requests.
  bool get isRateLimited => status == 429;

  /// Network error or timeout: nothing was answered.
  bool get isNetwork => status == 0;

  @override
  String toString() => 'BillstratoException($status $code): $message';

  static BillstratoException fromResponse(int status, Object? body, {String? requestId, double? retryAfter}) {
    final b = body is Map ? body : const {};
    final msg = b['error'] is String ? b['error'] as String : 'HTTP $status';
    Map<String, List<String>>? fields;
    final fe = b['field_errors'];
    if (fe is Map) {
      fields = {
        for (final e in fe.entries)
          '${e.key}': [
            for (final v in (e.value is List ? e.value as List : [e.value])) '$v'
          ]
      };
    }
    return BillstratoException(msg, status: status, code: b['error_code'] is String ? b['error_code'] as String : null, fieldErrors: fields, requestId: requestId, retryAfter: retryAfter);
  }
}

/// A webhook signature did not match, or the event is too old.
class SignatureVerificationException extends BillstratoException {
  SignatureVerificationException(super.message, {required super.code}) : super(status: 400);
}
