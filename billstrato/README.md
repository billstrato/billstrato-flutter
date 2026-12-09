# Billstrato for Dart

[![ci](https://github.com/billstrato/billstrato-flutter/actions/workflows/ci.yml/badge.svg)](https://github.com/billstrato/billstrato-flutter/actions/workflows/ci.yml) [![pub](https://img.shields.io/pub/v/billstrato.svg)](https://pub.dev/packages/billstrato)

The pure Dart core of [Billstrato](https://billstrato.com): one billing layer for Stripe, PayPal, Mollie, Klarna, the App Store and Google Play. Runs in Flutter apps, on Dart servers (Dart Frog, Serverpod, shelf) and in CLI tools.

```yaml
dependencies:
  billstrato: ^0.1.0
```

Flutter apps that sell in the stores use [`billstrato_flutter`](https://pub.dev/packages/billstrato_flutter), which builds on this package.

## In an app: `BillstratoClient`

Publishable key plus a customer token from your server. It reads and acts for that one customer only.

```dart
import 'package:billstrato/billstrato.dart';

final billstrato = BillstratoClient(
  publishableKey: 'pk_live_...',
  customerToken: () => myApi.billstratoToken(), // asked again when the token expired
);

if (await billstrato.hasEntitlement('pro')) showPro();
billstrato.customerChanges.listen((c) => print(c.activeEntitlements)); // entitlements or credits changed

final paywall = await billstrato.getPaywall(platform: 'web');
final checkout = await billstrato.startCheckout(priceId: paywall.current!.packages.first.priceId, successUrl: '...', cancelUrl: '...');
// open checkout.url: the provider's own payment page
```

Also: `signInAnonymously`, `waitForEntitlement`, `manageLink`, `cancelSubscription`, `resolveDiscount`, `attributeReferral`, `syncAppStoreTransaction`, `syncPlayPurchase`, `signPromotionalOffer`.

## On a server: `BillstratoServer`

```dart
final billstrato = BillstratoServer(Platform.environment['BILLSTRATO_SECRET_KEY']!);

await billstrato.upsertCustomer(userId, email: email);
final session = await billstrato.createSession(userId); // hand session.token to the app
if (await billstrato.hasEntitlement(userId, 'pro')) { ... }
await billstrato.consumeCredits(userId, 'coins', 5, idempotencyKey: 'render-${render.id}');
final link = await billstrato.manageLink(userId, returnUrl: 'https://app.example/account');

// Free access and credits: one entitlement for January, a whole product, 100 coins a month that lapse
await billstrato.grant(userId, 'pro', startsAt: DateTime.utc(2027, 1, 1), expiresAt: DateTime.utc(2027, 2, 1));
await billstrato.createComp(userId, product: 'pro_monthly');
await billstrato.createCreditGrant(userId, 'coins', 100, interval: 'month', expiresAfter: 'period');
final given = await billstrato.customerGrants(userId); // grants, comps, credit grants, expiring credits
```

`updateGrant`/`revokeGrant`, `updateComp`/`revokeComp` and `updateCreditGrant`/`revokeCreditGrant` change or end them; `addCredits(..., expiresAt:)` books credits that lapse.

Anything else: `billstrato.request('POST', '/catalog/products/upsert', body: {...}, retrySafe: true)`. The full API is at https://billstrato.com/docs/api.

## Webhooks

```dart
final event = constructEvent(await request.read().expand((x) => x).toList(), request.headers['billstrato-signature'], [secret]);
if (event.type == 'customer.entitlements_changed') await save(event.appUserId!, event.activeEntitlements);
```

Pass the raw body bytes. The same event may arrive twice: remember `event.id`. During a secret rotation pass both secrets.

## Errors and retries

Every failure is a `BillstratoException` with a stable `code` without the `billstrato.` prefix and helpers (`isNotFound`, `isConflict`, `isPaymentRequired`, `isNetwork` ...). Reads and calls that are safe to repeat are retried twice with backoff and `Retry-After`; checkouts, grants, comps and credit grants carry an idempotency key that stays the same across retries.

## Development

```bash
dart test                                                   # unit tests
BILLSTRATO_TEST_ENV=../../.test-env.json dart test --tags integration   # against a local API
```

## License

MIT
