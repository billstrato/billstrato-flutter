import 'errors.dart';
import 'models.dart';
import 'transport.dart';

/// The server client for Dart backends (Dart Frog, Serverpod, shelf). Keep the secret key on the server.
///
/// ```dart
/// final billstrato = BillstratoServer(Platform.environment['BILLSTRATO_SECRET_KEY']!);
/// if (await billstrato.hasEntitlement(userId, 'pro')) ...
/// ```
///
/// Covers what an app backend needs; anything else: [request].
class BillstratoServer {
  late final Transport _t;

  BillstratoServer(String secretKey, {BillstratoOptions options = const BillstratoOptions()}) {
    if (!RegExp(r'^sk_(test|live)_').hasMatch(secretKey)) {
      throw ArgumentError('BillstratoServer needs a secret key (sk_test_... or sk_live_...).');
    }
    _t = Transport(options, () async => {'Authorization': 'Bearer $secretKey'}, userAgent: 'billstrato-dart/$sdkVersion');
  }

  /// Any route: `request('GET', '/console_customers/count')`.
  Future<T> request<T>(String method, String path, {Map<String, Object?>? query, Map<String, Object?>? body, bool retrySafe = false, String? idempotencyKey}) =>
      _t.request<T>(method, path, query: query, body: body, retrySafe: retrySafe, idempotencyKey: idempotencyKey);

  /// Everything about one customer.
  Future<CustomerInfo> customerInfo(String appUserId) async => CustomerInfo.fromJson(await _t.request<Map<String, Object?>>('GET', '/customers/info', query: {'app_user_id': appUserId}));

  /// `null` for unknown customers.
  Future<CustomerInfo?> findCustomer(String appUserId) async {
    try {
      return await customerInfo(appUserId);
    } on BillstratoException catch (e) {
      if (e.isNotFound) return null;
      rethrow;
    }
  }

  /// May this customer use [entitlement] right now?
  Future<bool> hasEntitlement(String appUserId, String entitlement) async => (await findCustomer(appUserId))?.hasEntitlement(entitlement) ?? false;

  Future<CustomerInfo> upsertCustomer(String appUserId, {String? email, String? displayName, String? country, String? locale, Map<String, Object?>? attributes}) async =>
      CustomerInfo.fromJson(await _t.request<Map<String, Object?>>('POST', '/customers/upsert',
          body: {'app_user_id': appUserId, 'email': email, 'display_name': displayName, 'country': country, 'locale': locale, 'attributes': attributes}, retrySafe: true));

  /// A short-lived token for the app (with the publishable key).
  Future<CustomerSession> createSession(String appUserId, {int? ttlMinutes}) async =>
      CustomerSession.fromJson(await _t.request<Map<String, Object?>>('POST', '/customers/session', body: {'app_user_id': appUserId, 'ttl_minutes': ttlMinutes}, retrySafe: true));

  Future<Map<String, Object?>> grant(String appUserId, String entitlement, {int? days, String? note}) =>
      _t.request('POST', '/customers/grant', body: {'app_user_id': appUserId, 'entitlement': entitlement, 'days': days, 'note': note}, idempotent: true);

  Future<Map<String, Object?>> revoke(String appUserId, String entitlement, {String? reason}) =>
      _t.request('POST', '/customers/revoke', body: {'app_user_id': appUserId, 'entitlement': entitlement, 'reason': reason}, retrySafe: true);

  /// Books credits once per [idempotencyKey]; never below zero (402 `insufficient_credits`). Returns the balance.
  Future<({int balance, bool replayed})> adjustCredits(String appUserId, String entitlement, int delta, {required String idempotencyKey, String? note}) async {
    if (delta == 0) throw ArgumentError('delta must not be 0');
    final r = await _t.request<Map<String, Object?>>('POST', '/customers/credits',
        body: {'app_user_id': appUserId, 'entitlement': entitlement, 'delta': delta, 'idempotency_key_body': idempotencyKey, 'note': note}, retrySafe: true);
    return (balance: (r['balance'] as num).toInt(), replayed: r['replayed'] == true);
  }

  Future<({int balance, bool replayed})> consumeCredits(String appUserId, String entitlement, int amount, {required String idempotencyKey, String? note}) =>
      adjustCredits(appUserId, entitlement, -amount.abs(), idempotencyKey: idempotencyKey, note: note);

  Future<({int balance, bool replayed})> addCredits(String appUserId, String entitlement, int amount, {required String idempotencyKey, String? note}) =>
      adjustCredits(appUserId, entitlement, amount.abs(), idempotencyKey: idempotencyKey, note: note);

  /// Starts a hosted checkout; redirect to [Checkout.url].
  Future<Checkout> createCheckout(String appUserId,
          {required List<Map<String, Object?>> items, required String successUrl, required String cancelUrl, String provider = 'auto', String? discountCode, Map<String, Object?>? metadata}) async =>
      Checkout.fromJson(await _t.request<Map<String, Object?>>('POST', '/checkout/create',
          body: {'app_user_id': appUserId, 'provider': provider, 'items': items, 'success_url': successUrl, 'cancel_url': cancelUrl, 'discount_code': discountCode, 'metadata': metadata},
          idempotent: true));

  /// One link where the customer manages the subscription at whoever bills them.
  Future<ManageLink> manageLink(String appUserId, {String? subscriptionId, String? returnUrl, int? expiresInHours}) async =>
      ManageLink.fromJson(await _t.request<Map<String, Object?>>('POST', '/subscriptions/manage_link',
          body: {'app_user_id': appUserId, 'subscription_uuid': subscriptionId, 'return_url': returnUrl, 'expires_in_hours': expiresInHours}, retrySafe: true));

  /// `at_period_end` (default) or `immediately`.
  Future<Map<String, Object?>> cancelSubscription(String subscriptionId, {String mode = 'at_period_end', String? reason}) =>
      _t.request('POST', '/subscriptions/cancel', body: {'subscription_uuid': subscriptionId, 'mode': mode, 'reason': reason}, retrySafe: true);

  /// Moves an anonymous customer into a signed-in one.
  Future<Map<String, Object?>> alias(String fromAppUserId, String toAppUserId) =>
      _t.request('POST', '/customers/alias', body: {'from_app_user_id': fromAppUserId, 'to_app_user_id': toAppUserId}, retrySafe: true);

  /// Erases personal data (GDPR Art. 17). Stops renewals at the provider first.
  Future<Map<String, Object?>> erase(String appUserId, {bool force = false}) => _t.request('POST', '/customers/erase', body: {'app_user_id': appUserId, 'force': force}, retrySafe: true);

  /// Plays a sandbox scenario, e.g. `subscription_started`.
  Future<Map<String, Object?>> simulate(String scenario, {String? appUserId, String? productIdentifier, String? provider}) =>
      _t.request('POST', '/events/simulate', body: {'scenario': scenario, 'app_user_id': appUserId, 'product_identifier': productIdentifier, 'provider': provider});

  /// Records the customer's answer to an opt-in price increase collected in your app.
  Future<Map<String, Object?>> decidePriceChange(String subscriptionId, {required bool accept}) =>
      _t.request('POST', '/subscriptions/price_change/decide', body: {'subscription_uuid': subscriptionId, 'accept': accept}, retrySafe: true);

  /// Database, Redis, worker and queue state of the API (`ok`, `degraded`, `down`).
  Future<Map<String, Object?>> ready() => _t.request('GET', '/health/ready');

  void close() => _t.close();
}
