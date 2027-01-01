import 'errors.dart';
import 'models.dart';
import 'transport.dart';

/// RFC 3339 in UTC, as the API expects.
String? _ts(DateTime? d) => d?.toUtc().toIso8601String();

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

  /// Gives an entitlement for free: until revoked, for [days], or until [expiresAt]. A future [startsAt] schedules it.
  /// Returns `{id, entitlement, starts_at, expires_at, status}`.
  Future<Map<String, Object?>> grant(String appUserId, String entitlement, {int? days, DateTime? startsAt, DateTime? expiresAt, String? note}) => _t.request('POST', '/customers/grant',
      body: {'app_user_id': appUserId, 'entitlement': entitlement, 'days': days, 'starts_at': _ts(startsAt), 'expires_at': _ts(expiresAt), 'note': note}, idempotent: true);

  /// Everything the customer was given: `{customer, grants, comps, credit_grants, expiring_credits}`.
  Future<Map<String, Object?>> customerGrants(String appUserId) => _t.request('GET', '/customers/grants', query: {'app_user_id': appUserId});

  /// Changes the end or the note of one manual or referral grant. An [expiresAt] in the past ends it now.
  Future<Map<String, Object?>> updateGrant(String grantId, {DateTime? expiresAt, bool untilRevoked = false, String? note}) =>
      _t.request('POST', '/customers/grants/update', body: {'grant_uuid': grantId, 'expires_at': _ts(expiresAt), 'until_revoked': untilRevoked ? true : null, 'note': note}, retrySafe: true);

  /// Ends one manual or referral grant now.
  Future<Map<String, Object?>> revokeGrant(String grantId, {String? reason}) => _t.request('POST', '/customers/grants/revoke', body: {'grant_uuid': grantId, 'reason': reason}, retrySafe: true);

  /// Gives a catalogue product for free (by [product] identifier or [priceId]): its feature entitlements, and its
  /// credits each period like a subscription. Until revoked unless [expiresAt] or [days].
  Future<Map<String, Object?>> createComp(String appUserId, {String? product, String? priceId, DateTime? startsAt, DateTime? expiresAt, int? days, String? note}) {
    if (product == null && priceId == null) throw ArgumentError('createComp needs product or priceId');
    return _t.request('POST', '/customers/comps/create',
        body: {'app_user_id': appUserId, 'product': product, 'price_uuid': priceId, 'starts_at': _ts(startsAt), 'expires_at': _ts(expiresAt), 'days': days, 'note': note}, idempotent: true);
  }

  /// Changes the end or the note of a comp and all its grants.
  Future<Map<String, Object?>> updateComp(String compId, {DateTime? expiresAt, bool untilRevoked = false, String? note}) =>
      _t.request('POST', '/customers/comps/update', body: {'comp_uuid': compId, 'expires_at': _ts(expiresAt), 'until_revoked': untilRevoked ? true : null, 'note': note}, retrySafe: true);

  /// Ends all grants of a comp now and stops its refills. Credits already booked stay.
  Future<Map<String, Object?>> revokeComp(String compId, {String? reason}) => _t.request('POST', '/customers/comps/revoke', body: {'comp_uuid': compId, 'reason': reason}, retrySafe: true);

  /// Books credits automatically. [interval]: once (default), day, week, month, year. [mode]: add (default) or top_up.
  /// [expiresAfter] (`period`, `30d`, `2w`, `3m`, `1y`) or [expiresAt] lets bookings lapse.
  Future<Map<String, Object?>> createCreditGrant(String appUserId, String entitlement, int amount,
          {String? interval, String? mode, DateTime? startsAt, DateTime? endsAt, String? expiresAfter, DateTime? expiresAt, String? note}) =>
      _t.request('POST', '/customers/credit_grants/create',
          body: {
            'app_user_id': appUserId,
            'entitlement': entitlement,
            'amount': amount,
            'interval': interval,
            'mode': mode,
            'starts_at': _ts(startsAt),
            'ends_at': _ts(endsAt),
            'expires_after': expiresAfter,
            'expires_at': _ts(expiresAt),
            'note': note
          },
          idempotent: true);

  /// Changes a credit grant from its next booking on. `expiresAfter: 'none'` removes the lapse.
  Future<Map<String, Object?>> updateCreditGrant(String creditGrantId,
          {int? amount, String? mode, DateTime? endsAt, bool untilRevoked = false, String? expiresAfter, DateTime? expiresAt, String? note}) =>
      _t.request('POST', '/customers/credit_grants/update',
          body: {
            'credit_grant_uuid': creditGrantId,
            'amount': amount,
            'mode': mode,
            'ends_at': _ts(endsAt),
            'until_revoked': untilRevoked ? true : null,
            'expires_after': expiresAfter,
            'expires_at': _ts(expiresAt),
            'note': note
          },
          retrySafe: true);

  /// Stops further bookings. Credits already booked stay and lapse as booked.
  Future<Map<String, Object?>> revokeCreditGrant(String creditGrantId, {String? reason}) =>
      _t.request('POST', '/customers/credit_grants/revoke', body: {'credit_grant_uuid': creditGrantId, 'reason': reason}, retrySafe: true);

  Future<Map<String, Object?>> revoke(String appUserId, String entitlement, {String? reason}) =>
      _t.request('POST', '/customers/revoke', body: {'app_user_id': appUserId, 'entitlement': entitlement, 'reason': reason}, retrySafe: true);

  /// Books credits once per [idempotencyKey]; never below zero (402 `insufficient_credits`). Returns the balance.
  /// [expiresAt] (only for a positive delta): what is not spent by then lapses.
  Future<({int balance, bool replayed})> adjustCredits(String appUserId, String entitlement, int delta, {required String idempotencyKey, String? note, DateTime? expiresAt}) async {
    if (delta == 0) throw ArgumentError('delta must not be 0');
    final r = await _t.request<Map<String, Object?>>('POST', '/customers/credits',
        body: {'app_user_id': appUserId, 'entitlement': entitlement, 'delta': delta, 'idempotency_key_body': idempotencyKey, 'note': note, 'expires_at': _ts(expiresAt)}, retrySafe: true);
    return (balance: (r['balance'] as num).toInt(), replayed: r['replayed'] == true);
  }

  Future<({int balance, bool replayed})> consumeCredits(String appUserId, String entitlement, int amount, {required String idempotencyKey, String? note}) =>
      adjustCredits(appUserId, entitlement, -amount.abs(), idempotencyKey: idempotencyKey, note: note);

  Future<({int balance, bool replayed})> addCredits(String appUserId, String entitlement, int amount, {required String idempotencyKey, String? note, DateTime? expiresAt}) =>
      adjustCredits(appUserId, entitlement, amount.abs(), idempotencyKey: idempotencyKey, note: note, expiresAt: expiresAt);

  /// Starts a hosted checkout; redirect to [Checkout.url]. [eligibilityChecked]: your server has checked itself that
  /// this customer may buy products with `requires_entitlement`, for example because it gave them the plan.
  Future<Checkout> createCheckout(String appUserId,
          {required List<Map<String, Object?>> items,
          required String successUrl,
          required String cancelUrl,
          String provider = 'auto',
          String? discountCode,
          Map<String, Object?>? metadata,
          bool? eligibilityChecked}) async =>
      Checkout.fromJson(await _t.request<Map<String, Object?>>('POST', '/checkout/create',
          body: {
            'app_user_id': appUserId,
            'provider': provider,
            'items': items,
            'success_url': successUrl,
            'cancel_url': cancelUrl,
            'discount_code': discountCode,
            'metadata': metadata,
            'eligibility_checked': eligibilityChecked
          },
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
  Future<EraseResult> erase(String appUserId, {bool force = false}) async =>
      EraseResult.fromJson(await _t.request<Map<String, Object?>>('POST', '/customers/erase', body: {'app_user_id': appUserId, 'force': force}, retrySafe: true));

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
