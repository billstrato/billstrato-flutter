import 'dart:async';
import 'dart:convert';

import 'package:billstrato_flutter/billstrato_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart' show InAppPurchasePlatformAddition;
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';

const customerId = '7b6f7f3e-7c7e-4b5e-9a35-0d6d0e6f4c11';

/// The store: what it sells, what the account owns, and how it answers to a purchase.
class FakeStore implements InAppPurchase {
  final updates = StreamController<List<PurchaseDetails>>.broadcast();
  final catalog = <ProductDetails>[];
  final owned = <GooglePlayPurchaseDetails>[];
  final asked = <Set<String>>[];
  final bought = <PurchaseParam>[];
  final consumed = <bool>[];
  final finished = <String>[];
  FutureOr<bool> Function(PurchaseParam param)? onBuy;
  void Function()? onRestore;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => updates.stream;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<String> countryCode() async => 'DE';
  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> identifiers) async {
    asked.add(identifiers);
    final found = catalog.where((d) => identifiers.contains(d.id)).toList();
    return ProductDetailsResponse(productDetails: found, notFoundIDs: identifiers.difference({for (final d in found) d.id}).toList());
  }

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    bought.add(purchaseParam);
    return await onBuy?.call(purchaseParam) ?? true;
  }

  @override
  Future<bool> buyConsumable({required PurchaseParam purchaseParam, bool autoConsume = true}) {
    // The plugin asserts this on Apple platforms.
    assert(autoConsume || defaultTargetPlatform == TargetPlatform.android);
    consumed.add(autoConsume);
    return buyNonConsumable(purchaseParam: purchaseParam);
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async => finished.add(purchase.verificationData.serverVerificationData);
  @override
  Future<void> restorePurchases({String? applicationUserName}) async => onRestore?.call();
  @override
  T getPlatformAddition<T extends InAppPurchasePlatformAddition?>() => FakePlayAddition(this) as T;
}

class FakePlayAddition implements InAppPurchaseAndroidPlatformAddition {
  final FakeStore store;
  FakePlayAddition(this.store);
  @override
  Future<QueryPurchaseDetailsResponse> queryPastPurchases({String? applicationUserName}) async => QueryPurchaseDetailsResponse(pastPurchases: store.owned);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PricingPhaseWrapper phase(String price, int micros) =>
    PricingPhaseWrapper(billingCycleCount: 0, billingPeriod: 'P1M', formattedPrice: price, priceAmountMicros: micros, priceCurrencyCode: 'EUR', recurrenceMode: RecurrenceMode.infiniteRecurring);

/// `app_pro` with two base plans; the offer for codes comes first, as Google Play does it.
List<ProductDetails> playSubscription() => GooglePlayProductDetails.fromProductDetails(ProductDetailsWrapper(
      description: '',
      name: 'Pro',
      productId: 'app_pro',
      productType: ProductType.subs,
      title: 'Pro',
      subscriptionOfferDetails: [
        SubscriptionOfferDetailsWrapper(
            basePlanId: 'monthly', offerId: 'free-month', offerTags: const [], offerIdToken: 'tok-free', pricingPhases: [phase('Kostenlos', 0), phase('11,99 €', 11990000)]),
        SubscriptionOfferDetailsWrapper(basePlanId: 'monthly', offerTags: const [], offerIdToken: 'tok-monthly', pricingPhases: [phase('11,99 €', 11990000)]),
        SubscriptionOfferDetailsWrapper(
            basePlanId: 'yearly', offerId: 'free-month', offerTags: const [], offerIdToken: 'tok-yearly-free', pricingPhases: [phase('Kostenlos', 0), phase('119,99 €', 119990000)]),
        SubscriptionOfferDetailsWrapper(basePlanId: 'yearly', offerTags: const [], offerIdToken: 'tok-yearly', pricingPhases: [phase('119,99 €', 119990000)]),
      ],
    ));

ProductDetails plain(String id, String price, double raw) => ProductDetails(id: id, title: id, description: '', price: price, rawPrice: raw, currencyCode: 'EUR');

ProductDetails playPack() => GooglePlayProductDetails.fromProductDetails(const ProductDetailsWrapper(
      description: '',
      name: '1000 Credits',
      productId: 'credits_1000',
      productType: ProductType.inapp,
      title: '1000 Credits',
      oneTimePurchaseOfferDetails: OneTimePurchaseOfferDetailsWrapper(formattedPrice: '4,99 €', priceAmountMicros: 4990000, priceCurrencyCode: 'EUR'),
    )).single;

GooglePlayPurchaseDetails playPurchase(String product, String token, {bool acknowledged = false, bool renews = true}) => GooglePlayPurchaseDetails.fromPurchase(PurchaseWrapper(
      orderId: 'GPA.1',
      packageName: 'app',
      purchaseTime: 1,
      purchaseToken: token,
      signature: '',
      products: [product],
      isAutoRenewing: renews,
      originalJson: '{}',
      isAcknowledged: acknowledged,
      purchaseState: PurchaseStateWrapper.purchased,
    )).single;

/// How Google Play answers when no purchase came of it: without a product id.
PurchaseDetails playNothing(PurchaseStatus status, [BillingResponse? response]) => PurchaseDetails(
      purchaseID: '',
      productID: '',
      status: status,
      transactionDate: null,
      verificationData: PurchaseVerificationData(localVerificationData: '', serverVerificationData: '', source: 'google_play'),
    )..error = response == null ? null : IAPError(source: 'google_play', code: 'purchase_error', message: '$response');

PurchaseDetails applePurchase(String product, String jws, {PurchaseStatus status = PurchaseStatus.purchased}) => SK2PurchaseDetails(
      productID: product,
      purchaseID: status == PurchaseStatus.canceled ? null : '2000000',
      verificationData: PurchaseVerificationData(localVerificationData: '', serverVerificationData: jws, source: 'app_store'),
      transactionDate: '1',
      status: status,
    );

Package package(String identifier, String kind, {String? ios, String? android}) => Package.fromJson({
      'identifier': identifier,
      'price_id': 'p-$identifier',
      'amount_minor': 799,
      'currency': 'EUR',
      'interval': kind == 'subscription' ? 'month' : '',
      'product': {'id': 'x', 'identifier': identifier, 'name': identifier, 'kind': kind},
      'store_ids': {if (ios != null) 'app_store': ios, if (android != null) 'play_store': android},
    });

final monthly = package('monthly', 'subscription', ios: 'app_pro.monthly', android: 'app_pro:monthly');
final yearly = package('yearly', 'subscription', ios: 'app_pro.yearly', android: 'app_pro:yearly');
final pack = package('credits_1000', 'consumable', ios: 'credits_1000', android: 'credits_1000');

void main() {
  late FakeStore store;
  late List<({String path, Map<String, Object?> body})> sent;
  late List<Map<String, Object?>> subscriptions;
  late bool signedIn, reachable;
  late BillstratoPurchases purchases;
  late List<PurchaseDetails> unfinished;

  setUp(() {
    store = FakeStore();
    sent = [];
    subscriptions = [];
    unfinished = [];
    signedIn = reachable = true;
    final client = BillstratoClient(
      publishableKey: 'pk_test_x',
      customerToken: () async => signedIn ? 'cst' : null,
      options: BillstratoOptions(
        httpClient: MockClient((r) async {
          if (r.method == 'POST') {
            if (!reachable || r.headers['X-Billstrato-Customer'] == null) {
              return http.Response(jsonEncode({'error': 'no', 'error_code': 'billstrato.customer_required'}), 401);
            }
            sent.add((path: r.url.path, body: jsonDecode(r.body) as Map<String, Object?>));
          }
          return http.Response(
              jsonEncode({
                'result': {
                  'customer': {'id': customerId, 'app_user_id': 'u'},
                  'entitlements': sent.isEmpty
                      ? {}
                      : {
                          'pro': {'identifier': 'pro', 'active': true}
                        },
                  'credits': {},
                  'subscriptions': subscriptions,
                }
              }),
              200);
        }),
      ),
    );
    purchases = BillstratoPurchases(client, inAppPurchase: store, unfinishedAppStoreTransactions: () async => unfinished);
  });

  tearDown(() async {
    await purchases.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  group('Google Play', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      store.catalog.addAll([...playSubscription(), playPack()]);
    });

    test('shows the prices of the base plans, not those of the offers', () async {
      final products = await purchases.storeProducts([monthly, yearly, pack, package('gone', 'subscription', android: 'app_gone:monthly')]);
      expect(store.asked.single, {'app_pro', 'credits_1000', 'app_gone'}, reason: 'Google Play knows no base plans here');
      expect({for (final e in products.entries) e.key.identifier: e.value.price}, {'monthly': '11,99 €', 'yearly': '119,99 €', 'credits_1000': '4,99 €'});
      expect(products[yearly]!.basePlanId, 'yearly');
      expect(products[yearly]!.rawPrice, 119.99);
      expect(products[yearly]!.currencyCode, 'EUR');
    });

    test('buys the base plan of the package and unlocks it before it is finished', () async {
      store.onBuy = (_) {
        store.updates.add([playPurchase('app_pro', 'token-1')]);
        return true;
      };
      final result = await purchases.purchase(yearly);
      expect(result.outcome, PurchaseOutcome.purchased);
      expect(result.customer!.hasEntitlement('pro'), isTrue);
      final param = store.bought.single as GooglePlayPurchaseParam;
      expect((param.offerToken, param.applicationUserName, param.changeSubscriptionParam), ('tok-yearly', customerId, null));
      expect(sent.single.path, endsWith('/client/receipts/play_store'));
      expect(sent.single.body, {'purchase_token': 'token-1', 'product_id': 'app_pro', 'purchase_kind': 'subscription'});
      expect(store.finished, ['token-1']);
    });

    test('a code buys its offer on the same base plan', () async {
      store.onBuy = (_) {
        store.updates.add([playPurchase('app_pro', 'token-1')]);
        return true;
      };
      const offer = GoogleOffer('FREE', storeProductId: 'app_pro:yearly', offerId: 'free-month', basePlanId: '');
      expect((await purchases.purchase(yearly, discount: offer)).outcome, PurchaseOutcome.purchased);
      expect((store.bought.single as GooglePlayPurchaseParam).offerToken, 'tok-yearly-free');

      final refused = await purchases.purchase(monthly, discount: const GoogleOffer('X', storeProductId: 'app_pro', offerId: 'gone', basePlanId: 'monthly'));
      expect(refused.outcome, PurchaseOutcome.failed);
      expect(store.bought, hasLength(1), reason: 'never the full price instead');
    });

    test('closing the sheet ends the purchase, although Google Play names no product', () async {
      store.onBuy = (_) {
        store.updates.add([playNothing(PurchaseStatus.canceled, BillingResponse.userCanceled)]);
        return true;
      };
      expect((await purchases.purchase(monthly).timeout(const Duration(seconds: 2))).outcome, PurchaseOutcome.canceled);
      expect((await purchases.purchase(monthly).timeout(const Duration(seconds: 2))).outcome, PurchaseOutcome.canceled, reason: 'and the next one can start');
    });

    test('changes the plan of a running subscription', () async {
      store.owned.add(playPurchase('app_pro', 'old', acknowledged: true));
      store.onBuy = (_) {
        store.updates.add([playPurchase('app_pro', 'new')]);
        return true;
      };
      await purchases.purchase(yearly, playReplacement: ReplacementMode.chargeFullPrice);
      final change = (store.bought.single as GooglePlayPurchaseParam).changeSubscriptionParam!;
      expect(change.oldPurchaseDetails.verificationData.serverVerificationData, 'old');
      expect(change.replacementMode, ReplacementMode.chargeFullPrice);
    });

    test('a change for the end of the period has no purchase yet', () async {
      store.owned.add(playPurchase('app_pro', 'old', acknowledged: true));
      store.onBuy = (_) {
        store.updates.add([playNothing(PurchaseStatus.purchased)]);
        return true;
      };
      expect((await purchases.purchase(monthly, playReplacement: ReplacementMode.deferred)).outcome, PurchaseOutcome.pending);
      expect(sent, isEmpty);
    });

    test('a canceled plan that still runs is bought again, another one is changed', () async {
      store.owned.add(playPurchase('app_pro', 'old', acknowledged: true, renews: false));
      subscriptions.add({
        'id': 's',
        'provider': 'play_store',
        'status': 'canceled',
        'external_product_id': 'app_pro:monthly',
        'current_period_end': DateTime.now().add(const Duration(days: 3)).toUtc().toIso8601String()
      });
      store.onBuy = (_) {
        store.updates.add([playPurchase('app_pro', 'new')]);
        return true;
      };
      await purchases.purchase(monthly);
      await purchases.purchase(yearly);
      expect([for (final p in store.bought.cast<GooglePlayPurchaseParam>()) p.changeSubscriptionParam?.oldPurchaseDetails.verificationData.serverVerificationData], [null, 'old']);
    });

    test('a subscription of another Google account is not sold a second time', () async {
      subscriptions.add({'id': 's', 'provider': 'play_store', 'status': 'active', 'auto_renew': true, 'external_product_id': 'app_pro:monthly'});
      final result = await purchases.purchase(yearly);
      expect(result.outcome, PurchaseOutcome.failed);
      expect((result.error as BillstratoException).code, 'other_store_account');
      expect(store.bought, isEmpty);
      store.onBuy = (_) {
        store.updates.add([playPurchase('credits_1000', 'pack-1', renews: false)]);
        return true;
      };
      expect((await purchases.purchase(pack)).outcome, PurchaseOutcome.purchased, reason: 'a top-up is no matter of it');
    });

    test('top-ups are consumed by the server', () async {
      store.onBuy = (_) {
        store.updates.add([playPurchase('credits_1000', 'pack-1', renews: false)]);
        return true;
      };
      expect((await purchases.purchase(pack)).outcome, PurchaseOutcome.purchased);
      expect(store.consumed, [false]);
      expect(sent.single.body['purchase_kind'], 'one_time');
    });

    test('a top-up that was paid but never arrived is delivered, not sold again', () async {
      store.owned.add(playPurchase('credits_1000', 'pack-0', renews: false));
      store.onBuy = (_) {
        store.updates.add([playNothing(PurchaseStatus.error, BillingResponse.itemAlreadyOwned)]);
        return true;
      };
      final result = await purchases.purchase(pack);
      expect(result.outcome, PurchaseOutcome.purchased);
      expect(sent.single.body['purchase_token'], 'pack-0');

      // Or Google Play does not even open the sheet.
      store.onBuy = (_) => false;
      expect((await purchases.purchase(pack)).outcome, PurchaseOutcome.purchased);
      store.owned.clear();
      expect((await purchases.purchase(pack)).outcome, PurchaseOutcome.failed);
    });

    test('syncPending delivers what was paid before sign-in, and keeps it when that fails', () async {
      store.owned.addAll([playPurchase('app_pro', 'open'), playPurchase('credits_1000', 'done', acknowledged: true, renews: false)]);
      signedIn = false;
      expect((await purchases.syncPending()).single.outcome, PurchaseOutcome.failed);
      expect(store.finished, isEmpty);

      signedIn = true;
      purchases.client.setCustomerToken(null);
      final results = await Future.wait([purchases.syncPending(), purchases.syncPending()]);
      expect(results.first.single.outcome, PurchaseOutcome.purchased);
      expect(sent.map((s) => s.body['purchase_token']), ['open'], reason: 'once, and nothing Billstrato already has');
      expect(sent.single.body['purchase_kind'], 'subscription');
      expect(store.finished, ['open']);
    });

    test('restore waits until everything has arrived', () async {
      store.onRestore = () => store.updates.add([playPurchase('app_pro', 'a', acknowledged: true)..status = PurchaseStatus.restored]);
      expect((await purchases.restore()).hasEntitlement('pro'), isTrue);

      reachable = false;
      await expectLater(purchases.restore(), throwsA(isA<BillstratoException>()));

      store.onRestore = () => store.updates.add([]);
      expect((await purchases.restore()).id, customerId, reason: 'nothing to restore is no error');
    });

    test('two taps are one purchase', () async {
      final sheet = Completer<bool>();
      store.onBuy = (_) => sheet.future;
      final first = purchases.purchase(monthly), second = purchases.purchase(monthly);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      sheet.complete(true);
      store.updates.add([playPurchase('app_pro', 't')]);
      expect([(await first).outcome, (await second).outcome], [PurchaseOutcome.purchased, PurchaseOutcome.purchased]);
      expect(store.bought, hasLength(1));
    });

    test('results also tells of purchases the app did not start', () async {
      await purchases.start();
      final next = purchases.results.first;
      store.updates.add([playPurchase('app_pro', 'elsewhere')]);
      expect((await next).outcome, PurchaseOutcome.purchased);
      expect((await next).storeProductId, 'app_pro');
    });
  });

  group('App Store', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      store.catalog.addAll([plain('app_pro.monthly', '11,99 €', 11.99), plain('app_pro.yearly', '119,99 €', 119.99), plain('credits_1000', '4,99 €', 4.99)]);
    });

    test('buys a subscription and a top-up', () async {
      store.onBuy = (p) {
        store.updates.add([applePurchase(p.productDetails.id, 'jws-${p.productDetails.id}')]);
        return true;
      };
      expect((await purchases.purchase(monthly)).outcome, PurchaseOutcome.purchased);
      expect((await purchases.purchase(pack)).outcome, PurchaseOutcome.purchased);
      expect(store.consumed, [true], reason: 'anything else is an assertion error in the plugin');
      expect(store.bought.first.applicationUserName, customerId);
      expect(sent.map((s) => s.body['signed_transaction']), ['jws-app_pro.monthly', 'jws-credits_1000']);
      expect((await purchases.storeProducts([monthly]))[monthly]!.price, '11,99 €');
    });

    test('closing the sheet leaves nothing to finish', () async {
      store.onBuy = (p) {
        store.updates.add([applePurchase(p.productDetails.id, '', status: PurchaseStatus.canceled)]);
        return true;
      };
      expect((await purchases.purchase(monthly)).outcome, PurchaseOutcome.canceled);
      expect(store.finished, isEmpty);
    });

    test('an unfinished purchase is delivered instead of an error', () async {
      unfinished.add(applePurchase('credits_1000', 'jws-old'));
      store.onBuy = (_) => throw PlatformException(code: 'storekit_duplicate_product_object');
      expect((await purchases.purchase(pack)).outcome, PurchaseOutcome.purchased);
      expect(sent.single.body['signed_transaction'], 'jws-old');
      expect(store.finished, ['jws-old']);
    });

    test('syncPending delivers unfinished transactions', () async {
      unfinished.add(applePurchase('app_pro.monthly', 'jws-code'));
      expect((await purchases.syncPending()).single.outcome, PurchaseOutcome.purchased);
      expect(store.finished, ['jws-code']);
    });

    test('Ask to Buy is pending, and the approval comes later', () async {
      store.onBuy = (p) {
        store.updates.add([applePurchase(p.productDetails.id, '', status: PurchaseStatus.pending)]);
        return true;
      };
      expect((await purchases.purchase(monthly)).outcome, PurchaseOutcome.pending);
      final approved = purchases.results.first;
      store.updates.add([applePurchase('app_pro.monthly', 'jws-approved')]);
      expect((await approved).outcome, PurchaseOutcome.purchased);
    });
  });
}
