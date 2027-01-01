# Changelog

## 0.1.8 (2027-01-01)

- Maintenance release.

## 0.1.7 (2026-12-29)

- Maintenance release.

## 0.1.6 (2026-12-29)

- Maintenance release.

## 0.1.5 (2026-12-29)

- Fixed: Google Play subscriptions could not be bought, because the base plan was part of the product id asked for. `purchase` now also picks the base plan of the package.
- Fixed: `purchase` never returned when the customer closed the Google Play sheet.
- Fixed: buying a consumable on iOS stopped with an assertion error in debug builds.
- `storeProducts` returns what the store charges this person, formatted by the store.
- Google Play: a purchase of another base plan changes the running subscription instead of selling a second one (`playReplacement`, `replaces`).
- `syncPending` delivers purchases that were paid while the app was closed, offline or without a signed-in customer. A paid purchase that never arrived is delivered when the customer buys the product again.
- `results`: the outcome of every purchase, also of those the app did not start.
- `restore` waits until every purchase has arrived, and throws when none could be restored.

## 0.1.4 (2026-12-17)

- Maintenance release.

## 0.1.3 (2026-12-10)

- Maintenance release.

## 0.1.2 (2026-12-09)

- Supports in_app_purchase_android 0.5 (Google Play Billing Library 8) as well as 0.4.
- Needs in_app_purchase_storekit 0.4.1 or later (StoreKit 2 promotional offers) and in_app_purchase_android 0.4.0+2 or later (Google Play offer tokens); earlier versions never worked.
- Declares its platforms: Android, iOS and macOS.

## 0.1.1 (2026-12-09)

- Maintenance release.

## 0.1.0

- First release.
- `BillstratoPurchases`: App Store (StoreKit 2) and Google Play purchases through in_app_purchase, restore, Apple offer codes, App Store promotional offers, Google Play offers, manage subscription, web checkout, install referrer attribution.
- `EntitlementBuilder` and `EntitlementGate` widgets.
- `SharedPreferencesTokenStore` for anonymous customers.
