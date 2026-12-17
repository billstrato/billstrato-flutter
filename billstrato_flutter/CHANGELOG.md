# Changelog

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
