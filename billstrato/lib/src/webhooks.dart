import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'errors.dart';

/// A verified webhook event. `type` is e.g. `customer.entitlements_changed`; `data` depends on it.
class BillstratoEvent {
  /// Stable id. The same event may arrive twice: remember it and skip repeats.
  final String id;
  final String type;
  final String apiVersion;
  final String environment;
  final String projectId;
  final DateTime? createdAt;
  final Map<String, Object?> data;

  BillstratoEvent.fromJson(Map<String, Object?> j)
      : id = '${j['id']}',
        type = '${j['type']}',
        apiVersion = '${j['api_version'] ?? ''}',
        environment = '${j['environment'] ?? ''}',
        projectId = '${j['project_id'] ?? ''}',
        createdAt = DateTime.tryParse('${j['created_at']}'),
        data = (j['data'] as Map?)?.map((k, v) => MapEntry('$k', v)) ?? const {};

  /// `app_user_id` of the customer the event is about, if any.
  String? get appUserId {
    final c = data['customer'];
    return c is Map ? c['app_user_id'] as String? : null;
  }

  /// For `customer.entitlements_changed`: every entitlement the customer owns now.
  List<String> get activeEntitlements => [for (final x in (data['active'] as List? ?? const [])) '$x'];

  /// The product: an identifier, or `{id, identifier}` in `product.entitlements_changed`.
  String? get productIdentifier {
    final p = data['product'];
    if (p is String) return p;
    if (p is Map) return p['identifier'] as String?;
    return null;
  }

  /// `subscription.price_change_scheduled` with mode `opt_in`: the customer's consent page.
  String? get consentUrl => data['consent_url'] as String?;

  /// `subscription.action_required`: where the customer confirms the payment (3-D Secure).
  String? get hostedInvoiceUrl => data['hosted_invoice_url'] as String?;

  /// `credits.*`: the entitlement, the change (negative for `credits.expired`) and the balance after it.
  String? get entitlement => data['entitlement'] as String?;
  int? get delta => (data['delta'] as num?)?.toInt();
  int? get balance => (data['balance'] as num?)?.toInt();

  /// `credits.expired`: the booking whose rest lapsed.
  String? get lotId => data['lot_id'] as String?;

  /// `credits.granted` from a comp or credit grant (reason `grant`): its id, and when these credits lapse.
  String? get grantId => data['grant_id'] as String?;
  DateTime? get expiresAt => data['expires_at'] is String ? DateTime.tryParse(data['expires_at'] as String) : null;
}

/// Every event type Billstrato sends.
const eventTypes = <String>[
  'customer.entitlements_changed',
  'customer.erased',
  'customer.merged',
  'customer.purchase_shared',
  'customer.purchase_transferred',
  'customer.product_changed',
  'product.entitlements_changed',
  'subscription.pending',
  'subscription.trial_started',
  'subscription.trial_converted',
  'subscription.trial_ending',
  'subscription.activated',
  'subscription.renewed',
  'subscription.extended',
  'subscription.canceled',
  'subscription.uncanceled',
  'subscription.grace_period_entered',
  'subscription.payment_failed',
  'subscription.billing_recovered',
  'subscription.action_required',
  'subscription.paused',
  'subscription.resumed',
  'subscription.product_changed',
  'subscription.change_scheduled',
  'subscription.change_canceled',
  'subscription.replaced',
  'subscription.duplicate',
  'subscription.expired',
  'subscription.revoked',
  'subscription.reactivated',
  'subscription.price_change_scheduled',
  'subscription.price_change_reminder',
  'subscription.price_change_pending',
  'subscription.price_change_accepted',
  'subscription.price_change_declined',
  'subscription.price_change_applied',
  'order.pending',
  'order.paid',
  'order.partially_refunded',
  'order.refunded',
  'order.disputed',
  'order.dispute_won',
  'order.canceled',
  'order.failed',
  'order.duplicate',
  'payment.pending',
  'payment.succeeded',
  'payment.failed',
  'refund.pending',
  'refund.succeeded',
  'refund.failed',
  'refund.requested',
  'chargeback.succeeded',
  'chargeback_reversal.succeeded',
  'credits.granted',
  'credits.consumed',
  'credits.deducted',
  'credits.expired',
  'checkout.completed',
  'checkout.processing',
  'checkout.expired',
  'checkout.failed',
  'discount.redeemed',
  'referral.attributed',
  'referral.rewarded',
  'legal.cancellation_received',
  'legal.withdrawal_received',
  'catalog.sync_failed',
];

/// Billstrato's header: `t=<unix seconds>,v1=<hex>[,v1=<hex>]`.
const signatureHeader = 'billstrato-signature';

/// Builds the header Billstrato would send. For tests of your handler.
String signPayload(List<int> body, String secret, {int? timestamp}) {
  final t = timestamp ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final mac = Hmac(sha256, utf8.encode(secret)).convert([...utf8.encode('$t.'), ...body]);
  return 't=$t,v1=$mac';
}

bool _equal(String a, String b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return d == 0;
}

/// Checks a delivery's signature. Pass the raw body bytes, before any JSON parser. During a secret
/// rotation pass both secrets. Throws [SignatureVerificationException].
void verifySignature(List<int> body, String? header, List<String> secrets, {Duration tolerance = const Duration(minutes: 5), DateTime? now}) {
  if (header == null || header.isEmpty) throw SignatureVerificationException('The Billstrato-Signature header is missing', code: 'signature_missing');
  int? t;
  final sigs = <String>[];
  for (final part in header.split(',')) {
    final i = part.indexOf('=');
    if (i < 0) continue;
    final k = part.substring(0, i).trim();
    final v = part.substring(i + 1).trim();
    if (k == 't') t = int.tryParse(v);
    if (k == 'v1') sigs.add(v.toLowerCase());
  }
  if (t == null || sigs.isEmpty) throw SignatureVerificationException('The Billstrato-Signature header is malformed', code: 'signature_malformed');
  final nowS = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
  if ((nowS - t).abs() > tolerance.inSeconds) throw SignatureVerificationException('The signature is too old', code: 'signature_expired');
  for (final s in secrets) {
    final want = signPayload(body, s, timestamp: t).split('v1=').last;
    if (sigs.any((g) => _equal(g, want))) return;
  }
  throw SignatureVerificationException('The signature does not match. Check the endpoint secret.', code: 'signature_mismatch');
}

/// Verifies and parses a delivery.
BillstratoEvent constructEvent(List<int> body, String? header, List<String> secrets, {Duration tolerance = const Duration(minutes: 5), DateTime? now}) {
  verifySignature(body, header, secrets, tolerance: tolerance, now: now);
  return BillstratoEvent.fromJson((jsonDecode(utf8.decode(body)) as Map).map((k, v) => MapEntry('$k', v)));
}
