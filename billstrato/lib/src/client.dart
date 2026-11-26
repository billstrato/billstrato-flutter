import 'dart:async';
import 'dart:convert';

import 'errors.dart';
import 'models.dart';
import 'transport.dart';

/// Where an anonymous customer's token is remembered between app starts.
/// billstrato_flutter brings one backed by shared_preferences.
abstract class TokenStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Keeps the token for the lifetime of the process only.
class MemoryTokenStore implements TokenStore {
  final _m = <String, String>{};
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
  @override
  Future<void> delete(String key) async => _m.remove(key);
}

/// For apps and anything a customer holds: the publishable key and one customer token. It can only read
/// and act for that one customer.
///
/// ```dart
/// final billstrato = BillstratoClient(
///   publishableKey: 'pk_live_...',
///   customerToken: () => api.get('/billstrato-token'), // your server: customers.createSession
/// );
/// if (await billstrato.hasEntitlement('pro')) showPro();
/// ```
class BillstratoClient {
  final String publishableKey;
  final Future<String?> Function()? _tokenSource;
  final Duration cacheTtl;
  final TokenStore tokenStore;
  late final Transport _t;

  String? _token;
  CustomerInfo? _cached;
  DateTime? _cachedAt;
  Future<CustomerInfo>? _inflight;
  final _changes = StreamController<CustomerInfo>.broadcast();

  /// [customerToken] fetches a fresh token from your server; it is asked again when the token expired.
  /// Without it, call [signInAnonymously] or [setCustomerToken].
  BillstratoClient({
    required this.publishableKey,
    Future<String?> Function()? customerToken,
    this.cacheTtl = const Duration(seconds: 60),
    TokenStore? tokenStore,
    BillstratoOptions options = const BillstratoOptions(),
  })  : _tokenSource = customerToken,
        tokenStore = tokenStore ?? MemoryTokenStore() {
    if (!RegExp(r'^pk_(test|live)_').hasMatch(publishableKey)) {
      throw ArgumentError('BillstratoClient needs a publishable key (pk_test_... or pk_live_...). Never ship a secret key in an app.');
    }
    _t = Transport(options, () async {
      final h = {'X-Billstrato-Key': publishableKey};
      final tok = await _currentToken();
      if (tok != null) h['X-Billstrato-Customer'] = tok;
      return h;
    });
  }

  String get _storeKey => 'billstrato.customer.${publishableKey.substring(publishableKey.length - 8)}';

  /// sandbox for pk_test_ keys, production for pk_live_ keys.
  String get environment => publishableKey.startsWith('pk_live_') ? 'production' : 'sandbox';

  Future<String?> _currentToken() async {
    if (_token != null) return _token;
    if (_tokenSource != null) return _token = await _tokenSource();
    return _token = await tokenStore.read(_storeKey);
  }

  /// Replaces the customer, e.g. after sign-in.
  void setCustomerToken(String? token) {
    _token = token;
    _cached = null;
  }

  Future<T> _call<T>(String method, String path, {Map<String, Object?>? body, Map<String, Object?>? query, bool retrySafe = true}) async {
    try {
      return await _t.request<T>(method, path, body: body, query: query, retrySafe: retrySafe);
    } on BillstratoException catch (e) {
      if (e.isAuthentication && e.code == 'invalid_customer_token' && _tokenSource != null) {
        _token = null;
        return _t.request<T>(method, path, body: body, query: query, retrySafe: retrySafe);
      }
      rethrow;
    }
  }

  // --- Paywall -------------------------------------------------------------------------------

  /// Offerings and prices. [platform] (`ios`, `android`, `web`) adds the store product ids.
  Future<Paywall> getPaywall({String? platform, String? country}) async =>
      Paywall.fromJson(await _call<Map<String, Object?>>('GET', '/client/catalog', query: {'platform': platform, 'country': country}));

  // --- Customer ------------------------------------------------------------------------------

  /// Creates an anonymous customer and remembers its token in [tokenStore].
  /// Your server later moves it into the real account with `customers/alias`.
  Future<({String id, String appUserId})> signInAnonymously({String? locale, String? country}) async {
    final r = await _call<Map<String, Object?>>('POST', '/client/anonymous', body: {'locale': locale, 'country': country}, retrySafe: false);
    _token = r['token'] as String;
    _cached = null;
    await tokenStore.write(_storeKey, _token!);
    final c = r['customer'] as Map;
    return (id: '${c['id']}', appUserId: '${c['app_user_id']}');
  }

  /// Forgets the customer on this device.
  Future<void> signOut() async {
    _token = null;
    _cached = null;
    await tokenStore.delete(_storeKey);
  }

  /// What the customer owns. Served from memory for [cacheTtl]; parallel calls share one request.
  Future<CustomerInfo> getCustomer({bool forceRefresh = false}) {
    final at = _cachedAt;
    if (!forceRefresh && _cached != null && at != null && DateTime.now().difference(at) < cacheTtl) return Future.value(_cached);
    return _inflight ??= _call<Map<String, Object?>>('GET', '/client/customer').then((j) {
      final info = CustomerInfo.fromJson(j);
      remember(info);
      return info;
    }).whenComplete(() => _inflight = null);
  }

  /// Stores fresh customer info (e.g. after a receipt) and tells listeners if anything changed.
  void remember(CustomerInfo info) {
    final before = _cached;
    _cached = info;
    _cachedAt = DateTime.now();
    if (before == null || jsonEncode(before.raw['entitlements']) != jsonEncode(info.raw['entitlements']) || jsonEncode(before.raw['credits']) != jsonEncode(info.raw['credits'])) {
      _changes.add(info);
    }
  }

  /// Emits whenever entitlements or credits change. Starts with the cached value if there is one.
  Stream<CustomerInfo> get customerChanges async* {
    if (_cached != null) yield _cached!;
    yield* _changes.stream;
  }

  /// The last known customer, without a request.
  CustomerInfo? get cachedCustomer => _cached;

  /// The only check your app needs: `if (await billstrato.hasEntitlement('pro'))`.
  Future<bool> hasEntitlement(String identifier, {bool forceRefresh = false}) async => (await getCustomer(forceRefresh: forceRefresh)).hasEntitlement(identifier);

  Future<int> credits(String identifier, {bool forceRefresh = false}) async => (await getCustomer(forceRefresh: forceRefresh)).creditsOf(identifier);

  /// Waits until an entitlement is active, e.g. after the customer comes back from a web checkout.
  Future<bool> waitForEntitlement(String identifier, {Duration timeout = const Duration(seconds: 60), Duration interval = const Duration(seconds: 2)}) async {
    final end = DateTime.now().add(timeout);
    while (true) {
      if (await hasEntitlement(identifier, forceRefresh: true)) return true;
      if (DateTime.now().isAfter(end)) return false;
      await Future<void>.delayed(interval);
    }
  }

  // --- Buying and managing on the web ------------------------------------------------------------

  /// Starts a hosted checkout for a catalog price (web and desktop; on iOS and Android sell through the
  /// store). Open [Checkout.url] in the browser.
  Future<Checkout> startCheckout(
          {required String priceId,
          required String successUrl,
          required String cancelUrl,
          String provider = 'auto',
          int? quantity,
          String? discountCode,
          List<String>? paymentMethods,
          String? locale}) async =>
      Checkout.fromJson(await _call<Map<String, Object?>>('POST', '/client/checkout',
          body: {
            'provider': provider,
            'price_uuid': priceId,
            'success_url': successUrl,
            'cancel_url': cancelUrl,
            'quantity': quantity,
            'discount_code': discountCode,
            'payment_methods': paymentMethods,
            'locale': locale
          },
          retrySafe: false));

  /// The page where the customer manages their subscription at whoever bills them.
  Future<ManageLink> manageLink({String? subscriptionId, String? returnUrl}) async =>
      ManageLink.fromJson(await _call<Map<String, Object?>>('POST', '/client/subscriptions/manage_link', body: {'subscription_uuid': subscriptionId, 'return_url': returnUrl}));

  /// Cancels at period end where Billstrato can. Store subscriptions return `managementUrl`: only Apple and Google can cancel them.
  Future<({bool canceled, String? managementUrl})> cancelSubscription(String subscriptionId) async {
    final r = await _call<Map<String, Object?>>('POST', '/client/subscriptions/cancel', body: {'subscription_uuid': subscriptionId});
    _cached = null;
    return (canceled: r['canceled'] == true, managementUrl: r['management_url'] as String?);
  }

  /// What to do with a promotion code on [platform] (`ios`, `android`, `web`).
  Future<ResolvedDiscount> resolveDiscount(String code, {required String platform, String? storeProductId}) async =>
      ResolvedDiscount.fromJson(await _call<Map<String, Object?>>('POST', '/client/discounts/resolve', body: {'code': code, 'platform': platform, 'store_product_id': storeProductId}));

  /// Attributes the customer to a referral code, or to the raw Google Play install referrer string.
  /// Organic installs answer `attributed: false`.
  Future<({bool attributed, String? reason})> attributeReferral({String? code, String? installReferrer}) async {
    final r = await _call<Map<String, Object?>>('POST', '/client/referrals/attribute', body: {'referral_code': code, 'install_referrer': installReferrer});
    return (attributed: r['attributed'] == true, reason: r['reason'] as String?);
  }

  // --- Store receipts ----------------------------------------------------------------------------

  /// Unlocks a StoreKit 2 transaction (JWS) and returns the updated customer.
  Future<CustomerInfo> syncAppStoreTransaction(String signedTransaction, {String? signedRenewalInfo}) async {
    final info =
        CustomerInfo.fromJson(await _call<Map<String, Object?>>('POST', '/client/receipts/app_store', body: {'signed_transaction': signedTransaction, 'signed_renewal_info': signedRenewalInfo}));
    remember(info);
    return info;
  }

  /// StoreKit 1 apps: unlocks everything in the base64 app receipt. Billstrato asks Apple for each transaction id,
  /// so older app versions can switch without an update.
  Future<CustomerInfo> syncAppStoreReceipt(String appReceipt) async {
    final info = CustomerInfo.fromJson(await _call<Map<String, Object?>>('POST', '/client/receipts/app_store', body: {'app_receipt': appReceipt}));
    remember(info);
    return info;
  }

  /// The price change behind a consent link (the token in `consent_url` of `subscription.price_change_scheduled`).
  Future<PriceChange> getPriceChange(String token) async => PriceChange.fromJson(await _call<Map<String, Object?>>('GET', '/public/price_change', query: {'token': token}));

  /// Accepts or declines an opt-in price increase. Declining ends the subscription with the paid period.
  Future<String> decidePriceChange(String token, {required bool accept}) async {
    final r = await _call<Map<String, Object?>>('POST', '/public/price_change/decide', body: {'token': token, 'accept': accept});
    return '${r['status'] ?? ''}';
  }

  /// Unlocks and acknowledges a Google Play purchase. [kind] is `subscription` or `one_time`.
  Future<CustomerInfo> syncPlayPurchase(String purchaseToken, {required String productId, required String kind}) async {
    final info =
        CustomerInfo.fromJson(await _call<Map<String, Object?>>('POST', '/client/receipts/play_store', body: {'purchase_token': purchaseToken, 'product_id': productId, 'purchase_kind': kind}));
    remember(info);
    return info;
  }

  /// Signs an App Store promotional offer.
  Future<PromotionalOfferSignature> signPromotionalOffer(String productId, String offerId) async =>
      PromotionalOfferSignature.fromJson(await _call<Map<String, Object?>>('POST', '/client/offers/app_store', body: {'product_id': productId, 'offer_id': offerId}));

  /// Stops the change stream and the HTTP client.
  Future<void> close() async {
    await _changes.close();
    _t.close();
  }
}
