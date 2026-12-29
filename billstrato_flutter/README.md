# Billstrato for Flutter

[![ci](https://github.com/billstrato/billstrato-flutter/actions/workflows/ci.yml/badge.svg)](https://github.com/billstrato/billstrato-flutter/actions/workflows/ci.yml) [![pub](https://img.shields.io/pub/v/billstrato_flutter.svg)](https://pub.dev/packages/billstrato_flutter)

App Store and Google Play purchases, restore, offer codes, Google Play offers, entitlement widgets and subscription management, connected to [Billstrato](https://billstrato.com): one billing layer for Stripe, PayPal, Mollie, Klarna and both stores.

```yaml
dependencies:
  billstrato_flutter: ^0.1.0
```

`billstrato_flutter` adds the store side to the pure Dart [`billstrato`](https://pub.dev/packages/billstrato) package, which it re-exports. Dart servers use `billstrato` alone.

## Quickstart

```dart
import 'package:billstrato_flutter/billstrato_flutter.dart';

final purchases = await BillstratoPurchases.configure(
  publishableKey: 'pk_live_...',
  customerToken: () => myApi.billstratoToken(), // your server: POST /customers/session
);
```

`configure` starts listening for store transactions right away, so purchases that finished while the app was closed (renewals, Ask to Buy, offer codes) still reach Billstrato. Call it once at start-up.

No accounts in your app? Leave out `customerToken` and call `await purchases.client.signInAnonymously()` on first start. The anonymous customer is remembered on the device; when the user later signs up, your server moves everything over with `customers/alias`.

### Gate a feature

```dart
EntitlementGate(
  client: purchases.client,
  entitlement: 'pro',
  fallback: const PaywallScreen(),
  child: const ProScreen(),
)

// or, for more control
EntitlementBuilder(
  client: purchases.client,
  entitlement: 'pro',
  builder: (context, active, customer) => Text(active ? 'Pro · ${customer!.creditsOf('coins')} coins' : 'Free'),
)
```

Both rebuild when the entitlements change and when the app comes back to the foreground. In code: `await purchases.client.hasEntitlement('pro')`.

### Paywall and purchase

```dart
final paywall = await purchases.client.getPaywall(platform: purchases.platform);
final offering = paywall.current!; // the default offering, changeable in the console without a release

// What the store charges this person, formatted by the store: "11,99 €". Missing: the store does not sell it here.
final products = await purchases.storeProducts(offering.packages);

for (final package in offering.packages) {
  // products[package]?.price, package.product.name, package.interval, package.trialDays
  // customer.canBuy(package): false when the product is only for customers with another entitlement (a top-up for
  // Pro). Do not offer it then: the App Store and Google Play would sell it anyway.
}

final result = await purchases.purchase(offering.packages.first);
switch (result.outcome) {
  case PurchaseOutcome.purchased: showThanks();   // result.customer has the new entitlements
  case PurchaseOutcome.pending:   showPending();  // Ask to Buy, slow payment methods
  case PurchaseOutcome.canceled:  break;
  case PurchaseOutcome.failed:    showError(result.error);
}
```

Show the price of `storeProducts` in an app, not `package.amountMinor`: the store charges in the customer's currency with their country's tax. Packages need an App Store or Google Play product id (import or map them in the console); a Google Play subscription is `product:base_plan`. What happens on `purchase`:

1. The store sheet opens. On iOS the purchase carries the Billstrato customer id as `appAccountToken` (Android: `obfuscatedAccountId`), so it finds its customer even after a reinstall.
2. The signed StoreKit 2 transaction or the Play purchase token goes to Billstrato, which verifies it with Apple or Google and unlocks the entitlements.
3. Only then is the transaction finished in the store. If anything fails on the way, the store keeps it. Call `purchases.syncPending()` after sign-in and when the app comes back to the foreground to deliver it; buying the product again delivers the paid purchase instead of selling it twice.

`purchases.results` tells of every purchase, also of those the app did not start: a redeemed offer code, an approved Ask to Buy, a renewal.

### Change the plan

The App Store changes between plans of one subscription group by itself. On Google Play, `purchase` changes the running subscription when the package is another base plan of it, and Google credits what is left of the old plan. Choose another way with `playReplacement`, and pass `replaces` to change between two different subscription products:

```dart
await purchases.purchase(yearly, playReplacement: ReplacementMode.chargeFullPrice);
```

A running subscription that belongs to another Google account cannot be changed on this phone: `purchase` fails with the code `other_store_account` instead of selling a second one.

### Restore

```dart
final customer = await purchases.restore(); // throws when there were purchases and none could be restored
```

### Promotion codes

```dart
final d = await purchases.client.resolveDiscount(code, platform: purchases.platform, storeProductId: package.storeProductId(purchases.platform));
switch (d) {
  case AppleOfferCode():        await purchases.redeemOfferCode(d);          // Apple's redeem page, code filled in
  case GoogleOffer():           await purchases.purchase(package, discount: d); // buys the matching Play offer
  case ApplePromotionalOffer(): await purchases.purchase(package, discount: d); // signed by Billstrato
  case CheckoutDiscount():      break; // web checkout only
}
```

App Review (3.1.1): inside an iOS app, discounts must be Apple offer codes or promotional offers. Do not accept your own codes or send iOS users to a web checkout for digital goods. `purchases.presentCodeRedemptionSheet()` opens Apple's own code sheet.

### Manage and cancel

```dart
await purchases.manageSubscription(androidPackageName: 'com.example.app');
```

Opens the App Store or Google Play subscription settings for store subscriptions, and Billstrato's manage link (Stripe portal, PayPal, Mollie page) for everything else.

### Web and desktop

```dart
if (purchases.platform == 'web') {
  await purchases.startWebCheckout(package, successUrl: 'https://app.example/thanks', cancelUrl: 'https://app.example/pricing');
  // back in the app:
  await purchases.client.waitForEntitlement('pro');
}
```

### Referrals from the Play Store

Read the install referrer with the [`play_install_referrer`](https://pub.dev/packages/play_install_referrer) package and pass it on:

```dart
final details = await PlayInstallReferrer.installReferrer;
await purchases.attributeInstallReferrer(details.installReferrer ?? '');
```

Billstrato finds `code=`, `ref=`, `referral=` or `referral_code=` inside. Organic installs simply return `false`. iOS has no install referrer: use a universal link, a code field, or the clipboard with the user's consent.

## Errors

Every call throws `BillstratoException` with a stable `code` (`insufficient_credits`, `already_subscribed`, `identified_customer_required` ...) and helpers like `isNotFound`, `isConflict`, `isNetwork`. Safe calls are retried with backoff.

## Testing

Use `pk_test_` keys: the sandbox, StoreKit testing and Play license testers. Scenarios can be played from the Billstrato console.

```bash
flutter test
```

## License

MIT
