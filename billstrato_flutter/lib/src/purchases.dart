import 'dart:async';

import 'package:billstrato/billstrato.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:url_launcher/url_launcher.dart';

import 'token_store.dart';

/// What happened to a purchase the app started.
enum PurchaseOutcome {
  /// Paid and unlocked. [PurchaseResult.customer] has the new entitlements.
  purchased,

  /// Waiting: Ask to Buy, a pending payment method. Billstrato unlocks it when the store confirms.
  pending,

  /// The customer closed the store sheet.
  canceled,

  /// The store or Billstrato failed. See [PurchaseResult.error].
  failed,
}

class PurchaseResult {
  final PurchaseOutcome outcome;
  final CustomerInfo? customer;
  final Object? error;

  /// The product id in the store. Empty where the store does not say (Google Play when a sheet is closed).
  final String storeProductId;
  const PurchaseResult(this.outcome, {this.customer, this.error, this.storeProductId = ''});
}

/// What the store charges this person for a package: their currency, their country's tax, their price tier.
/// Show this on a paywall in an app, not the amount of the catalog.
class StoreProduct {
  /// The product id in the App Store or Google Play, without the base plan.
  final String productId;

  /// Google Play only, for subscriptions.
  final String? basePlanId;
  final String title;

  /// Formatted by the store, e.g. `11,99 €`. For a subscription the regular price, never that of an offer.
  final String price;
  final double rawPrice;

  /// ISO 4217, e.g. `EUR`.
  final String currencyCode;

  /// The details of the plugin, for everything else.
  final ProductDetails details;

  const StoreProduct({required this.productId, this.basePlanId, required this.title, required this.price, required this.rawPrice, required this.currencyCode, required this.details});
}

/// Store purchases for Flutter apps, wired to Billstrato.
///
/// ```dart
/// final purchases = await BillstratoPurchases.configure(
///   publishableKey: 'pk_live_...',
///   customerToken: () => myApi.billstratoToken(), // your server: customers.createSession
/// );
/// final offering = (await purchases.client.getPaywall(platform: purchases.platform)).current!;
/// final result = await purchases.purchase(offering.packages.first);
/// if (result.outcome == PurchaseOutcome.purchased) showThanks();
/// ```
///
/// Every App Store and Google Play transaction, also renewals made while the app was closed, offer code
/// redemptions and Family Sharing, reaches Billstrato through [start]'s listener, which forwards it and only
/// then finishes it in the store. Billstrato also learns about them from the stores' server notifications.
class BillstratoPurchases {
  final BillstratoClient client;
  final InAppPurchase _iap;
  final Future<List<PurchaseDetails>> Function()? _unfinishedAppStore;
  StreamSubscription<List<PurchaseDetails>>? _sub;
  final _waiting = <String, Completer<PurchaseResult>>{};
  final _kinds = <String, String>{};
  final _results = StreamController<PurchaseResult>.broadcast();
  final _syncing = <Future<PurchaseResult>>{};
  Completer<void>? _delivered;
  Future<List<PurchaseResult>>? _pendingSync;

  BillstratoPurchases(this.client, {InAppPurchase? inAppPurchase, @visibleForTesting Future<List<PurchaseDetails>> Function()? unfinishedAppStoreTransactions})
      : _iap = inAppPurchase ?? InAppPurchase.instance,
        _unfinishedAppStore = unfinishedAppStoreTransactions;

  /// Creates the client (anonymous customers are remembered in shared_preferences) and starts listening.
  static Future<BillstratoPurchases> configure({required String publishableKey, Future<String?> Function()? customerToken, BillstratoOptions options = const BillstratoOptions()}) async {
    final p = BillstratoPurchases(BillstratoClient(publishableKey: publishableKey, customerToken: customerToken, tokenStore: SharedPreferencesTokenStore(), options: options));
    await p.start();
    return p;
  }

  /// `ios`, `android` or `web` for [BillstratoClient.getPaywall] and promotion codes.
  String get platform {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => 'ios',
      TargetPlatform.android => 'android',
      _ => 'web',
    };
  }

  bool get _isApple => platform == 'ios';

  /// What became of every purchase, also of those the app did not start itself: an offer code redeemed in the
  /// App Store, Ask to Buy that was approved, a renewal, a purchase that waited for a connection.
  Stream<PurchaseResult> get results => _results.stream;

  /// Listens for transactions. Call once, early, so purchases made while the app was closed are not lost.
  /// Needs StoreKit 2 on Apple platforms (the default since in_app_purchase_storekit 0.4): Billstrato
  /// verifies its signed transactions.
  Future<void> start() async {
    if (_sub != null || platform == 'web') return;
    _sub = _iap.purchaseStream.listen(_onPurchases, onError: (Object e) => _finish('', PurchaseResult(PurchaseOutcome.failed, error: e)));
  }

  /// Hands [result] to whoever waits for [productId]. Google Play names no product when the sheet is closed or
  /// fails; only one sheet is open at a time, so that answer is for everybody who waits.
  void _finish(String productId, PurchaseResult result) {
    final ids = productId.isEmpty ? _waiting.keys.toList() : [productId];
    for (final id in ids) {
      final waiter = _waiting.remove(id);
      if (waiter != null && !waiter.isCompleted) waiter.complete(result);
    }
    if (!_results.isClosed) _results.add(result);
  }

  Future<void> _onPurchases(List<PurchaseDetails> list) async {
    final running = [for (final p in list) _track(_handle(p))];
    if (_delivered case final d? when !d.isCompleted) d.complete();
    await Future.wait(running);
  }

  Future<PurchaseResult> _track(Future<PurchaseResult> work) {
    _syncing.add(work);
    return work.whenComplete(() => _syncing.remove(work));
  }

  /// Never throws: the result says what happened.
  Future<PurchaseResult> _handle(PurchaseDetails p) async {
    final PurchaseResult result;
    switch (p.status) {
      case PurchaseStatus.pending:
        result = PurchaseResult(PurchaseOutcome.pending, storeProductId: p.productID);
      case PurchaseStatus.canceled:
        await _complete(p);
        result = PurchaseResult(PurchaseOutcome.canceled, storeProductId: p.productID);
      case PurchaseStatus.error:
        await _complete(p);
        result = PurchaseResult(PurchaseOutcome.failed, error: p.error ?? StateError('The store reported an error without a reason'), storeProductId: p.productID);
      case PurchaseStatus.purchased || PurchaseStatus.restored:
        // Google Play accepts a plan change for the end of the period without a purchase to show for it.
        if (p.verificationData.serverVerificationData.isEmpty) {
          result = PurchaseResult(PurchaseOutcome.pending, storeProductId: p.productID);
          break;
        }
        PurchaseResult synced;
        try {
          final info = await _sync(p);
          // Finish only after Billstrato has it: an unfinished transaction is delivered again on the next start.
          await _complete(p);
          synced = PurchaseResult(PurchaseOutcome.purchased, customer: info, storeProductId: p.productID);
        } catch (e) {
          synced = PurchaseResult(PurchaseOutcome.failed, error: e, storeProductId: p.productID);
        }
        result = synced;
    }
    _finish(p.productID, result);
    return result;
  }

  Future<void> _complete(PurchaseDetails p) async {
    if (!p.pendingCompletePurchase || (_isApple && p.purchaseID == null)) return;
    try {
      await _iap.completePurchase(p);
    } catch (_) {
      // Already acknowledged by Billstrato's server, or nothing to finish.
    }
  }

  /// Sends purchases to Billstrato that the store still holds as unfinished: paid while the app was closed or
  /// offline, or before anybody signed in. Call it after sign-in and when the app comes back to the foreground.
  /// Answers with what became of them; an error keeps the purchase for the next time.
  Future<List<PurchaseResult>> syncPending() => _pendingSync ??= _syncPending().whenComplete(() => _pendingSync = null);

  Future<List<PurchaseResult>> _syncPending() async {
    if (platform == 'web') return const [];
    await start();
    final open = _isApple
        ? await (_unfinishedAppStore ?? _unfinishedTransactions)()
        : [
            for (final p in await _ownedPlayPurchases())
              if (!p.billingClientPurchase.isAcknowledged) p
          ];
    return Future.wait([
      for (final p in open)
        if (p.status == PurchaseStatus.purchased) _track(_handle(p))
    ]);
  }

  static Future<List<PurchaseDetails>> _unfinishedTransactions() async => [
        for (final t in await SK2Transaction.unfinishedTransactions())
          SK2PurchaseDetails(
            productID: t.productId,
            purchaseID: t.id,
            verificationData: PurchaseVerificationData(localVerificationData: t.jsonRepresentation ?? '', serverVerificationData: t.receiptData ?? '', source: 'app_store'),
            transactionDate: t.purchaseDate,
            status: PurchaseStatus.purchased,
          )
      ];

  /// Everything the Google Play account owns in this app. Empty when Play cannot be reached.
  Future<List<GooglePlayPurchaseDetails>> _ownedPlayPurchases() async => (await _iap.getPlatformAddition<InAppPurchaseAndroidPlatformAddition>().queryPastPurchases()).pastPurchases;

  /// What the store charges for [packages]. Packages the store does not know (not mapped, not approved yet, not
  /// sold in this country) are missing. Empty on the web.
  Future<Map<Package, StoreProduct>> storeProducts(Iterable<Package> packages) async {
    if (platform == 'web') return const {};
    final ids = {
      for (final p in packages)
        if (p.storeProductId(platform) case final id?) p: _StoreId.parse(id, apple: _isApple)
    };
    if (ids.isEmpty) return const {};
    final response = await _iap.queryProductDetails({for (final id in ids.values) id.product});
    if (response.productDetails.isEmpty && response.error != null) throw StateError('The store did not answer: ${response.error!.message}');
    return {
      for (final MapEntry(key: package, value: id) in ids.entries)
        if (_regular(response.productDetails, id) case final details?)
          package:
              StoreProduct(productId: id.product, basePlanId: id.basePlan, title: details.title, price: details.price, rawPrice: details.rawPrice, currencyCode: details.currencyCode, details: details)
    };
  }

  static SubscriptionOfferDetailsWrapper? _offerOf(ProductDetails d) =>
      d is GooglePlayProductDetails && d.subscriptionIndex != null ? d.productDetails.subscriptionOfferDetails![d.subscriptionIndex!] : null;

  /// The product, or the base plan of a Google Play subscription without any offer: those are meant for codes.
  static ProductDetails? _regular(List<ProductDetails> all, _StoreId id) => all.where((d) {
        if (d.id != id.product) return false;
        final offer = _offerOf(d);
        return offer == null || offer.offerId == null && (id.basePlan == null || offer.basePlanId == id.basePlan);
      }).firstOrNull;

  Future<CustomerInfo> _sync(PurchaseDetails p) {
    final token = p.verificationData.serverVerificationData;
    if (_isApple) return client.syncAppStoreTransaction(token);
    final kind = _kinds[p.productID] ?? (p is GooglePlayPurchaseDetails && p.billingClientPurchase.isAutoRenewing ? 'subscription' : 'one_time');
    return client.syncPlayPurchase(token, productId: p.productID, kind: kind);
  }

  /// Buys a package from the paywall in the App Store or Google Play.
  ///
  /// Pass the [ResolvedDiscount] of a promotion code to buy with a Google Play offer or an App Store
  /// promotional offer. Apple offer codes are redeemed with [redeemOfferCode] instead.
  ///
  /// Google Play: a customer who has another base plan of the same subscription changes it, and never pays for
  /// both. [playReplacement] says how; without it Google credits what is left of the old plan. When the running
  /// subscription belongs to another Google account the purchase fails with the code `other_store_account`. Pass the
  /// running subscription as [replaces] to change between two different subscription products. The App Store does
  /// the same on its own inside a subscription group.
  Future<PurchaseResult> purchase(Package package, {ResolvedDiscount? discount, ReplacementMode? playReplacement, Subscription? replaces}) async {
    final storeId = package.storeProductId(platform);
    if (storeId == null) {
      return PurchaseResult(PurchaseOutcome.failed, error: StateError('${package.identifier} has no ${_isApple ? 'App Store' : 'Google Play'} product id. Map it in the console.'));
    }
    final id = _StoreId.parse(storeId, apple: _isApple);
    // A second tap on the button is not a second purchase.
    if (_waiting[id.product] case final running?) return running.future;
    final done = _waiting[id.product] = Completer<PurchaseResult>();
    try {
      await start();
      final failed = await _buy(package, id, discount, playReplacement, replaces);
      if (failed != null && !done.isCompleted) {
        _waiting.remove(id.product);
        done.complete(failed);
      }
    } catch (e) {
      final delivered = _alreadyPaid(e) ? await _deliver(id.product) : null;
      _waiting.remove(id.product);
      if (!done.isCompleted) done.complete(delivered ?? PurchaseResult(PurchaseOutcome.failed, error: e, storeProductId: id.product));
    }
    final result = await done.future;
    if (result.outcome == PurchaseOutcome.failed && _alreadyPaid(result.error)) return await _deliver(id.product) ?? result;
    return result;
  }

  /// The store refuses because an earlier, paid purchase of the product never reached Billstrato.
  static bool _alreadyPaid(Object? error) => switch (error) {
        PlatformException(:final code) => code == 'storekit_duplicate_product_object',
        IAPError(:final message) => message == '${BillingResponse.itemAlreadyOwned}',
        _ => false,
      };

  /// Delivers that earlier purchase instead of selling it twice. null when there is none to deliver.
  Future<PurchaseResult?> _deliver(String productId, {bool onlyUnfinished = false}) async {
    final open = _isApple ? await (_unfinishedAppStore ?? _unfinishedTransactions)() : await _ownedPlayPurchases();
    PurchaseResult? last;
    for (final p in open.where((p) => p.productID == productId && p.status == PurchaseStatus.purchased && (!onlyUnfinished || p.pendingCompletePurchase))) {
      last = await _track(_handle(p));
    }
    return last;
  }

  /// Opens the store's sheet. The answer comes through the purchase stream; a result here means it never opened.
  Future<PurchaseResult?> _buy(Package package, _StoreId id, ResolvedDiscount? discount, ReplacementMode? playReplacement, Subscription? replaces) async {
    final productId = id.product;
    PurchaseResult failed(String why) => PurchaseResult(PurchaseOutcome.failed, error: StateError(why), storeProductId: productId);
    final customer = await client.getCustomer();
    final response = await _iap.queryProductDetails({productId});
    if (response.productDetails.isEmpty) return failed('The store does not know $productId: ${response.error?.message ?? response.notFoundIDs}');
    _kinds[productId] = package.isSubscription ? 'subscription' : 'one_time';

    final PurchaseParam param;
    if (_isApple) {
      final details = response.productDetails.first;
      param = discount is ApplePromotionalOffer
          ? Sk2PurchaseParam(
              productDetails: details,
              applicationUserName: customer.id,
              promotionalOffer: SK2PromotionalOffer(
                offerId: discount.offerId,
                signature:
                    SK2SubscriptionOfferSignature(keyID: discount.signature.keyId, nonce: discount.signature.nonce, timestamp: discount.signature.timestamp, signature: discount.signature.signature),
              ),
            )
          // appAccountToken is the Billstrato customer id: purchases find their customer even after a reinstall.
          : Sk2PurchaseParam(productDetails: details, applicationUserName: customer.id);
    } else {
      final ProductDetails? chosen;
      if (discount is GoogleOffer) {
        final basePlan = discount.basePlanId.isEmpty ? id.basePlan : discount.basePlanId;
        chosen = response.productDetails.where((d) {
          final offer = _offerOf(d);
          return offer != null && offer.offerId == discount.offerId && (basePlan == null || offer.basePlanId == basePlan);
        }).firstOrNull;
        if (chosen == null) return failed('Google Play does not offer ${discount.offerId} for $productId to this customer');
      } else {
        chosen = _regular(response.productDetails, id);
      }
      if (chosen is! GooglePlayProductDetails) return failed('Google Play has no base plan ${id.basePlan ?? ''} for $productId');
      param = GooglePlayPurchaseParam(
        productDetails: chosen,
        applicationUserName: customer.id,
        offerToken: chosen.offerToken,
        changeSubscriptionParam: package.isSubscription ? await _planChange(id, customer, playReplacement, replaces) : null,
      );
    }

    final started = package.product.kind == 'consumable'
        // Google Play: Billstrato consumes on the server after it booked the credits. The App Store has no such step.
        ? await _iap.buyConsumable(purchaseParam: param, autoConsume: _isApple)
        : await _iap.buyNonConsumable(purchaseParam: param);
    return started ? null : await _deliver(productId, onlyUnfinished: true) ?? failed('The store did not start the purchase');
  }

  /// The Google Play subscription that the new one takes the place of.
  Future<ChangeSubscriptionParam?> _planChange(_StoreId to, CustomerInfo customer, ReplacementMode? mode, Subscription? replaces) async {
    final from = replaces == null ? to.product : _StoreId.parse(replaces.externalProductId, apple: false).product;
    final owned = (await _ownedPlayPurchases()).where((p) => p.productID == from && p.status == PurchaseStatus.purchased).firstOrNull;
    if (owned == null) {
      // The customer's subscription belongs to another Google account: here it would be sold a second time.
      final elsewhere = customer.subscriptions.any((s) => s.provider == 'play_store' && s.autoRenew && s.status != 'expired' && _StoreId.parse(s.externalProductId, apple: false).product == from);
      if (elsewhere) throw BillstratoException('The subscription was bought with another Google account. Change it with that account.', status: 409, code: 'other_store_account');
      return null;
    }
    // The same plan again after a cancellation is an ordinary purchase to Google Play.
    final samePlan = replaces == null &&
        !owned.billingClientPurchase.isAutoRenewing &&
        customer.subscriptions.any((s) => s.provider == 'play_store' && s.externalProductId == '$to' && s.currentPeriodEnd != null && s.currentPeriodEnd!.isAfter(DateTime.now()));
    return samePlan ? null : ChangeSubscriptionParam(oldPurchaseDetails: owned, replacementMode: mode);
  }

  /// Sends every purchase of this store account to Billstrato again ("Restore purchases").
  /// Returns the customer afterwards. Throws when there were purchases and none of them could be restored.
  Future<CustomerInfo> restore({Duration timeout = const Duration(seconds: 30)}) async {
    await start();
    final outcomes = <PurchaseResult>[];
    final listening = _results.stream.listen(outcomes.add);
    final delivered = _delivered = Completer<void>();
    try {
      await _iap.restorePurchases(applicationUserName: (await client.getCustomer()).id);
      // The purchases arrive on the stream, some versions of the plugins send nothing when there are none.
      await delivered.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      await Future.wait(_syncing.toList()).timeout(timeout, onTimeout: () => const []);
      await Future<void>.delayed(Duration.zero); // the last results are on their way to the listener
    } finally {
      _delivered = null;
      await listening.cancel();
    }
    final failed = outcomes.where((r) => r.outcome == PurchaseOutcome.failed);
    if (failed.isNotEmpty && !outcomes.any((r) => r.outcome == PurchaseOutcome.purchased)) throw failed.first.error!;
    return client.getCustomer(forceRefresh: true);
  }

  /// Redeems an Apple offer code from [BillstratoClient.resolveDiscount]: opens Apple's redeem page with the
  /// code filled in. The redemption arrives as a transaction and unlocks through the listener.
  Future<bool> redeemOfferCode(AppleOfferCode code) async {
    if (code.redeemUrl.isNotEmpty) return launchUrl(Uri.parse(code.redeemUrl), mode: LaunchMode.externalApplication);
    await presentCodeRedemptionSheet();
    return true;
  }

  /// Apple's own sheet where the customer types an offer code.
  Future<void> presentCodeRedemptionSheet() async {
    if (!_isApple) throw UnsupportedError('Offer code redemption is an App Store feature');
    await _iap.getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>().presentCodeRedemptionSheet();
  }

  /// Opens where the customer manages a subscription: the store's settings for store subscriptions,
  /// otherwise Billstrato's manage link (Stripe portal, PayPal, Mollie page).
  Future<bool> manageSubscription({Subscription? subscription, String? returnUrl, String? androidPackageName}) async {
    final s = subscription ?? (await client.getCustomer()).subscriptions.where((x) => x.status == 'active' || x.status == 'trialing' || x.status == 'grace_period').firstOrNull;
    Uri target;
    if (s != null && s.provider == 'app_store') {
      target = Uri.parse('https://apps.apple.com/account/subscriptions');
    } else if (s != null && s.provider == 'play_store') {
      target = Uri.https('play.google.com', '/store/account/subscriptions', {
        'sku': s.externalProductId.split(':').first,
        if (androidPackageName != null) 'package': androidPackageName,
      });
    } else {
      target = Uri.parse((await client.manageLink(subscriptionId: s?.id, returnUrl: returnUrl)).bestUrl);
    }
    return launchUrl(target, mode: LaunchMode.externalApplication);
  }

  /// Web and desktop builds: a hosted checkout in the browser. App Review forbids this on iOS for digital goods.
  Future<bool> startWebCheckout(Package package, {required String successUrl, required String cancelUrl, String? discountCode}) async {
    final co = await client.startCheckout(priceId: package.priceId, successUrl: successUrl, cancelUrl: cancelUrl, discountCode: discountCode);
    return launchUrl(Uri.parse(co.url), mode: LaunchMode.externalApplication);
  }

  /// Sends the raw Google Play install referrer (read it with the `play_install_referrer` package) so
  /// the customer is attributed to the referral code in the store link.
  Future<bool> attributeInstallReferrer(String installReferrer) async => (await client.attributeReferral(installReferrer: installReferrer)).attributed;

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    await _results.close();
  }
}

/// A store id from the catalog. Google Play subscriptions are `product:base_plan`.
class _StoreId {
  final String product;
  final String? basePlan;
  const _StoreId(this.product, this.basePlan);

  factory _StoreId.parse(String id, {required bool apple}) {
    final colon = apple ? -1 : id.indexOf(':');
    return colon < 0 ? _StoreId(id, null) : _StoreId(id.substring(0, colon), id.substring(colon + 1));
  }

  @override
  String toString() => basePlan == null ? product : '$product:$basePlan';
}
