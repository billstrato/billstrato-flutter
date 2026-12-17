import 'dart:collection';

// Models for the Billstrato API. Money is an int in minor units (999 = 9.99). Every model keeps the
// complete JSON in [raw], so fields newer than this SDK stay reachable.

DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
String _str(Object? v) => v == null ? '' : '$v';
Map<String, Object?> _map(Object? v) => v is Map ? v.map((k, val) => MapEntry('$k', val)) : <String, Object?>{};
List<Map<String, Object?>> _list(Object? v) => v is List ? [for (final x in v) _map(x)] : const [];

/// One thing the customer may use. Ask for these, never for products or prices.
class Entitlement {
  final String identifier;
  final bool active;

  /// subscription, order, manual, referral ...
  final String source;
  final DateTime? since;

  /// null: lifetime.
  final DateTime? expiresAt;
  final bool? willRenew;
  final String? status;
  final String? provider;
  final String? ownership;
  final Map<String, Object?> raw;

  Entitlement.fromJson(Map<String, Object?> j)
      : identifier = _str(j['identifier']),
        active = j['active'] == true,
        source = _str(j['source']),
        since = _date(j['since']),
        expiresAt = _date(j['expires_at']),
        willRenew = j['will_renew'] as bool?,
        status = j['status'] as String?,
        provider = j['provider'] as String?,
        ownership = j['ownership'] as String?,
        raw = j;
}

class Subscription {
  final String id;
  final String provider;
  final String status;
  final bool autoRenew;
  final String? productId;
  final String? product;
  final String? productName;
  final String? priceId;
  final String externalProductId;
  final int amountMinor;
  final String currency;
  final DateTime? currentPeriodEnd;
  final DateTime? trialEnd;
  final DateTime? canceledAt;
  final String? managementUrl;
  final Map<String, Object?> raw;

  Subscription.fromJson(Map<String, Object?> j)
      : id = _str(j['id']),
        provider = _str(j['provider']),
        status = _str(j['status']),
        autoRenew = j['auto_renew'] == true,
        productId = j['product_id'] as String?,
        product = j['product'] as String?,
        productName = j['product_name'] as String?,
        priceId = j['price_id'] as String?,
        externalProductId = _str(j['external_product_id']),
        amountMinor = _int(j['amount_minor']),
        currency = _str(j['currency']),
        currentPeriodEnd = _date(j['current_period_end']),
        trialEnd = _date(j['trial_end']),
        canceledAt = _date(j['canceled_at']),
        managementUrl = (j['management_url'] as String?)?.isEmpty ?? true ? null : j['management_url'] as String,
        raw = j;

  /// Bought in the App Store or Google Play: only the store can cancel it.
  bool get isStore => provider == 'app_store' || provider == 'play_store';
}

/// What a customer owns. The same shape for the app (client) and the server; the server view has more lists.
class CustomerInfo {
  final String id;
  final String appUserId;
  final bool isAnonymous;
  final String? referralCode;
  final Map<String, Entitlement> entitlements;
  final Map<String, int> credits;

  /// Credits that lapse, earliest first: `{entitlement, amount, expires_at, lot_id}`.
  final List<Map<String, Object?>> expiringCredits;

  /// Charges that have a receipt or an invoice, for a "Download invoice" button.
  final List<Receipt> receipts;
  final List<Subscription> subscriptions;
  final List<Map<String, Object?>> orders;
  final DateTime? generatedAt;
  final Map<String, Object?> raw;

  CustomerInfo.fromJson(Map<String, Object?> j)
      : id = _str(_map(j['customer'])['id']),
        appUserId = _str(_map(j['customer'])['app_user_id']),
        isAnonymous = _map(j['customer'])['is_anonymous'] == true,
        referralCode = _map(j['customer'])['referral_code'] as String?,
        entitlements = {for (final e in _map(j['entitlements']).entries) e.key: Entitlement.fromJson(_map(e.value))},
        credits = {for (final e in _map(j['credits']).entries) e.key: _int(e.value)},
        expiringCredits = _list(j['expiring_credits']),
        receipts = [for (final r in _list(j['receipts'])) Receipt.fromJson(r)],
        subscriptions = [for (final s in _list(j['subscriptions'])) Subscription.fromJson(s)],
        orders = _list(j['orders']),
        generatedAt = _date(j['generated_at']),
        raw = j;

  /// The entitlement if it is active right now.
  Entitlement? activeEntitlement(String identifier) {
    final e = entitlements[identifier];
    return e != null && e.active ? e : null;
  }

  /// The only check your app needs.
  bool hasEntitlement(String identifier) => activeEntitlement(identifier) != null;

  /// Whether this customer may buy [package]: false when its product requires an entitlement they do not hold,
  /// e.g. a credit top-up for Pro only. Offer the subscription instead. Check it before every App Store and Google
  /// Play purchase, because the stores sell without asking; Billstrato's own checkout enforces it.
  bool canBuy(Package package) => package.product.requiresEntitlement.isEmpty || hasEntitlement(package.product.requiresEntitlement);

  /// Credit balance, 0 if none.
  int creditsOf(String identifier) => credits[identifier] ?? 0;

  /// Identifiers of every active entitlement.
  Set<String> get activeEntitlements => {
        for (final e in entitlements.values)
          if (e.active) e.identifier
      };
}

class ProductSummary {
  final String id;
  final String identifier;
  final String name;
  final String description;
  final String imageUrl;

  /// subscription, consumable, non_consumable, physical.
  final String kind;

  /// The entitlement a customer must hold to buy it, empty if everybody may. See [CustomerInfo.canBuy].
  final String requiresEntitlement;

  ProductSummary.fromJson(Map<String, Object?> j)
      : id = _str(j['id']),
        identifier = _str(j['identifier']),
        name = _str(j['name']),
        description = _str(j['description']),
        imageUrl = _str(j['image_url']),
        kind = _str(j['kind']),
        requiresEntitlement = _str(j['requires_entitlement']);
}

/// One price on the paywall.
class Package {
  final String identifier;
  final String priceId;
  final int amountMinor;
  final String currency;

  /// day, week, month, year; empty for one-time purchases.
  final String interval;
  final int intervalCount;
  final int trialDays;
  final ProductSummary product;

  /// The product id in the App Store (`app_store`) and Google Play (`play_store`), when mapped.
  final Map<String, String> storeIds;
  final Map<String, Object?> raw;

  Package.fromJson(Map<String, Object?> j)
      : identifier = _str(j['identifier']),
        priceId = _str(j['price_id']),
        amountMinor = _int(j['amount_minor']),
        currency = _str(j['currency']),
        interval = _str(j['interval']),
        intervalCount = j['interval_count'] == null ? 1 : _int(j['interval_count']),
        trialDays = _int(j['trial_days']),
        product = ProductSummary.fromJson(_map(j['product'])),
        storeIds = {
          for (final e in _map(j['store_ids']).entries)
            if (e.value != null) e.key: '${e.value}'
        },
        raw = j;

  bool get isSubscription => product.kind == 'subscription';

  /// The store product id for `ios` or `android`, if the package is sold there.
  String? storeProductId(String platform) => storeIds[platform == 'ios' ? 'app_store' : 'play_store'];
}

class Offering {
  final String identifier;
  final String name;
  final bool isDefault;
  final Map<String, Object?> metadata;
  final List<Package> packages;

  Offering.fromJson(Map<String, Object?> j)
      : identifier = _str(j['identifier']),
        name = _str(j['name']),
        isDefault = j['is_default'] == true,
        metadata = _map(j['metadata']),
        packages = [for (final p in _list(j['packages'])) Package.fromJson(p)];
}

class Paywall {
  final List<Offering> offerings;

  /// Web checkout providers connected in this environment.
  final List<String> checkoutProviders;

  Paywall.fromJson(Map<String, Object?> j)
      : offerings = [for (final o in _list(j['offerings'])) Offering.fromJson(o)],
        checkoutProviders = [for (final p in (j['checkout_providers'] is List ? j['checkout_providers'] as List : const [])) '$p'];

  /// The default offering, or the first one.
  Offering? get current => offerings.where((o) => o.isDefault).firstOrNull ?? offerings.firstOrNull;

  Offering? offering(String identifier) => offerings.where((o) => o.identifier == identifier).firstOrNull;
}

class Checkout {
  final String id;

  /// The provider's own payment page. Open it in the browser.
  final String url;
  final String provider;
  final int totalMinor;
  final String currency;
  final bool reused;

  Checkout.fromJson(Map<String, Object?> j)
      : id = _str(j['id']),
        url = _str(j['url']),
        provider = _str(j['provider']),
        totalMinor = _int(j['total_minor']),
        currency = _str(j['currency']),
        reused = j['reused'] == true;
}

class ManageLink {
  /// One link: forwards to the Stripe portal, PayPal, the App Store, Google Play or Billstrato's page.
  final String url;

  /// The provider's page itself, when there is exactly one subscription.
  final String? directUrl;
  final String kind;
  final DateTime? expiresAt;

  /// Personal one-click page where this customer cancels (BGB 312k), without typing a name.
  final String? cancelUrl;

  /// Personal one-click page where this customer withdraws (BGB 356a).
  final String? withdrawUrl;

  ManageLink.fromJson(Map<String, Object?> j)
      : url = _str(j['url']),
        directUrl = j['direct_url'] as String?,
        kind = _str(j['kind']),
        expiresAt = _date(j['expires_at']),
        cancelUrl = j['cancel_url'] as String?,
        withdrawUrl = j['withdraw_url'] as String?;

  /// Where to send the customer.
  String get bestUrl => directUrl ?? url;
}

/// A scheduled price change, as the customer sees it (from the token in `consent_url`).
class PriceChange {
  final bool open;
  final String status;
  final String mode;

  /// True while the customer still has to say yes or no.
  final bool needsAnswer;
  final DateTime? effectiveAt;
  final String product;
  final String currency;
  final int oldAmountMinor;
  final int newAmountMinor;
  final Map<String, Object?> raw;

  PriceChange.fromJson(Map<String, Object?> j)
      : open = j['open'] == true,
        status = _str(j['status']),
        mode = _str(j['mode']),
        needsAnswer = j['needs_answer'] == true,
        effectiveAt = _date(j['effective_at']),
        product = _str(j['product']),
        currency = _str(j['currency']),
        oldAmountMinor = (j['old_amount_minor'] as num?)?.toInt() ?? 0,
        newAmountMinor = (j['new_amount_minor'] as num?)?.toInt() ?? 0,
        raw = j;
}

class CustomerSession {
  final String token;
  final DateTime? expiresAt;
  final String customerId;
  final String appUserId;

  CustomerSession.fromJson(Map<String, Object?> j)
      : token = _str(j['token']),
        expiresAt = _date(j['expires_at']),
        customerId = _str(_map(j['customer'])['id']),
        appUserId = _str(_map(j['customer'])['app_user_id']);
}

/// Signature for an App Store promotional offer.
class PromotionalOfferSignature {
  final String keyId;
  final String nonce;
  final int timestamp;
  final String signature;

  /// Pass as appAccountToken / applicationUserName. It is the Billstrato customer id.
  final String appAccountToken;

  PromotionalOfferSignature.fromJson(Map<String, Object?> j)
      : keyId = _str(j['key_id']),
        nonce = _str(j['nonce']),
        timestamp = _int(j['timestamp']),
        signature = _str(j['signature']),
        appAccountToken = _str(j['app_account_token']);
}

/// What the app does with a promotion code on its platform.
sealed class ResolvedDiscount {
  final String code;
  const ResolvedDiscount(this.code);

  static ResolvedDiscount fromJson(Map<String, Object?> j) {
    final code = _str(j['code']);
    switch (j['kind']) {
      case 'apple_offer_code':
        return AppleOfferCode(code,
            storeProductId: _str(j['store_product_id']), offerCode: _str(j['offer_code']), redeemUrl: _str(j['redeem_url']), oneTime: j['one_time'] == true, expiresAt: _date(j['expires_at']));
      case 'apple_promotional_offer':
        return ApplePromotionalOffer(code, storeProductId: _str(j['store_product_id']), offerId: _str(j['offer_id']), signature: PromotionalOfferSignature.fromJson(_map(j['signature'])));
      case 'google_offer':
        return GoogleOffer(code, storeProductId: _str(j['store_product_id']), offerId: _str(j['offer_id']), basePlanId: _str(j['base_plan_id']));
      default:
        return CheckoutDiscount(code, discountType: _str(j['discount_type']), percentBps: _int(j['percent_bps']), amountMinor: _int(j['amount_minor']), currency: _str(j['currency']));
    }
  }
}

/// Web: pass the code to the checkout.
class CheckoutDiscount extends ResolvedDiscount {
  final String discountType;
  final int percentBps;
  final int amountMinor;
  final String currency;
  const CheckoutDiscount(super.code, {required this.discountType, required this.percentBps, required this.amountMinor, required this.currency});
}

/// iOS: open [redeemUrl] (or the code redemption sheet with [offerCode]).
class AppleOfferCode extends ResolvedDiscount {
  final String storeProductId;
  final String offerCode;
  final String redeemUrl;

  /// A personal one-time code from the stock (true) or one shared code (false).
  final bool oneTime;
  final DateTime? expiresAt;
  const AppleOfferCode(super.code, {required this.storeProductId, required this.offerCode, required this.redeemUrl, required this.oneTime, this.expiresAt});
}

/// iOS: buy [storeProductId] with this signed promotional offer (existing or lapsed subscribers only).
class ApplePromotionalOffer extends ResolvedDiscount {
  final String storeProductId;
  final String offerId;
  final PromotionalOfferSignature signature;
  const ApplePromotionalOffer(super.code, {required this.storeProductId, required this.offerId, required this.signature});
}

/// Android: buy [storeProductId] with the offer [offerId] on base plan [basePlanId].
class GoogleOffer extends ResolvedDiscount {
  final String storeProductId;
  final String offerId;
  final String basePlanId;
  const GoogleOffer(super.code, {required this.storeProductId, required this.offerId, required this.basePlanId});
}

/// The provider's documents of one charge. A link the provider does not have is null.
class Receipt {
  final String id;
  final String provider;
  final int amountMinor;
  final String currency;
  final String status;
  final DateTime? occurredAt;
  final String? receiptUrl;
  final String? invoiceUrl;
  final String? invoicePdf;
  final Map<String, Object?> raw;

  Receipt.fromJson(Map<String, Object?> j)
      : id = _str(j['id']),
        provider = _str(j['provider']),
        amountMinor = _int(j['amount_minor']),
        currency = _str(j['currency']),
        status = _str(j['status']),
        occurredAt = _date(j['occurred_at']),
        receiptUrl = _link(j['receipt_url']),
        invoiceUrl = _link(j['invoice_url']),
        invoicePdf = _link(j['invoice_pdf']),
        raw = j;
}

String? _link(Object? v) => v is String && v.isNotEmpty ? v : null;

/// The outcome of a GDPR erasure. It also is the JSON answer itself.
class EraseResult extends UnmodifiableMapView<String, Object?> {
  EraseResult.fromJson(super.json);

  bool get erased => this['erased'] == true;
  String get customerId => _str(this['customer_id']);

  /// Subscriptions that no longer renew.
  List<ErasedSubscription> get renewalsStopped => _subscriptions('renewals_stopped');

  /// Only the buyer can end these (App Store after a forced erasure). Tell them.
  List<ErasedSubscription> get stillRenewing => _subscriptions('still_renewing');

  List<ErasedSubscription> _subscriptions(String key) => [for (final s in _list(this[key])) (id: _str(s['id']), provider: _str(s['provider']))];
}

/// A subscription of an erased customer.
typedef ErasedSubscription = ({String id, String provider});
