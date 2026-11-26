import 'dart:async';

import 'package:billstrato/billstrato.dart';
import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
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
  const PurchaseResult(this.outcome, {this.customer, this.error});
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
  StreamSubscription<List<PurchaseDetails>>? _sub;
  final _waiting = <String, Completer<PurchaseResult>>{};
  final _kinds = <String, String>{};

  BillstratoPurchases(this.client, {InAppPurchase? inAppPurchase}) : _iap = inAppPurchase ?? InAppPurchase.instance;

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

  /// Listens for transactions. Call once, early, so purchases made while the app was closed are not lost.
  /// Needs StoreKit 2 on Apple platforms (the default since in_app_purchase_storekit 0.4): Billstrato
  /// verifies its signed transactions.
  Future<void> start() async {
    if (_sub != null || platform == 'web') return;
    _sub = _iap.purchaseStream.listen(_onPurchases, onError: (Object e) {
      for (final c in _waiting.values) {
        if (!c.isCompleted) c.complete(PurchaseResult(PurchaseOutcome.failed, error: e));
      }
      _waiting.clear();
    });
  }

  Future<void> _onPurchases(List<PurchaseDetails> list) async {
    for (final p in list) {
      final waiter = _waiting[p.productID];
      switch (p.status) {
        case PurchaseStatus.pending:
          if (waiter != null && !waiter.isCompleted) waiter.complete(const PurchaseResult(PurchaseOutcome.pending));
        case PurchaseStatus.canceled:
          _waiting.remove(p.productID);
          if (waiter != null && !waiter.isCompleted) waiter.complete(const PurchaseResult(PurchaseOutcome.canceled));
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
        case PurchaseStatus.error:
          _waiting.remove(p.productID);
          if (waiter != null && !waiter.isCompleted) waiter.complete(PurchaseResult(PurchaseOutcome.failed, error: p.error));
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
        case PurchaseStatus.purchased || PurchaseStatus.restored:
          try {
            final info = await _sync(p);
            // Finish only after Billstrato has it: an unfinished transaction is delivered again on the next start.
            if (p.pendingCompletePurchase) {
              try {
                await _iap.completePurchase(p);
              } catch (_) {
                // Already acknowledged by Billstrato's server.
              }
            }
            _waiting.remove(p.productID);
            if (waiter != null && !waiter.isCompleted) waiter.complete(PurchaseResult(PurchaseOutcome.purchased, customer: info));
          } catch (e) {
            _waiting.remove(p.productID);
            if (waiter != null && !waiter.isCompleted) waiter.complete(PurchaseResult(PurchaseOutcome.failed, error: e));
          }
      }
    }
  }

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
  Future<PurchaseResult> purchase(Package package, {ResolvedDiscount? discount}) async {
    await start();
    final productId = package.storeProductId(platform);
    if (productId == null) {
      return PurchaseResult(PurchaseOutcome.failed, error: StateError('${package.identifier} has no ${_isApple ? 'App Store' : 'Google Play'} product id. Map it in the console.'));
    }
    final customer = await client.getCustomer();
    final response = await _iap.queryProductDetails({productId});
    if (response.productDetails.isEmpty) {
      return PurchaseResult(PurchaseOutcome.failed, error: StateError('The store does not know $productId: ${response.error?.message ?? response.notFoundIDs}'));
    }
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
                signature: SK2SubscriptionOfferSignature(keyID: discount.signature.keyId, nonce: discount.signature.nonce, timestamp: discount.signature.timestamp, signature: discount.signature.signature),
              ),
            )
          // appAccountToken is the Billstrato customer id: purchases find their customer even after a reinstall.
          : Sk2PurchaseParam(productDetails: details, applicationUserName: customer.id);
    } else {
      final candidates = response.productDetails.whereType<GooglePlayProductDetails>().toList();
      GooglePlayProductDetails? chosen;
      if (discount is GoogleOffer) {
        chosen = candidates.where((d) {
          final o = d.subscriptionIndex == null ? null : d.productDetails.subscriptionOfferDetails?[d.subscriptionIndex!];
          return o != null && o.offerId == discount.offerId && (discount.basePlanId.isEmpty || o.basePlanId == discount.basePlanId);
        }).firstOrNull;
        if (chosen == null) return PurchaseResult(PurchaseOutcome.failed, error: StateError('Google Play does not offer ${discount.offerId} for $productId to this customer'));
      } else {
        // Without a code: the base plan, never a developer offer meant for codes.
        chosen = candidates.where((d) {
              final o = d.subscriptionIndex == null ? null : d.productDetails.subscriptionOfferDetails?[d.subscriptionIndex!];
              return o == null || o.offerId == null;
            }).firstOrNull ??
            candidates.firstOrNull;
      }
      if (chosen == null) return PurchaseResult(PurchaseOutcome.failed, error: StateError('No Google Play details for $productId'));
      param = GooglePlayPurchaseParam(productDetails: chosen, applicationUserName: customer.id, offerToken: chosen.offerToken);
    }

    final done = Completer<PurchaseResult>();
    _waiting[productId] = done;
    try {
      final started = package.product.kind == 'consumable'
          // Billstrato consumes on the server after it booked the credits.
          ? await _iap.buyConsumable(purchaseParam: param, autoConsume: false)
          : await _iap.buyNonConsumable(purchaseParam: param);
      if (!started) {
        _waiting.remove(productId);
        return const PurchaseResult(PurchaseOutcome.failed, error: 'The store did not start the purchase');
      }
    } catch (e) {
      _waiting.remove(productId);
      return PurchaseResult(PurchaseOutcome.failed, error: e);
    }
    return done.future;
  }

  /// Sends every purchase of this store account to Billstrato again ("Restore purchases").
  /// Returns the customer afterwards.
  Future<CustomerInfo> restore() async {
    await start();
    await _iap.restorePurchases(applicationUserName: (await client.getCustomer()).id);
    // Restored transactions arrive on the purchase stream; give them a moment, then read the result.
    await Future<void>.delayed(const Duration(seconds: 2));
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
  }
}
