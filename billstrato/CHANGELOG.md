# Changelog

## 0.1.8 (2027-01-01)

- `BillstratoServer.createCheckout` takes `eligibilityChecked`: your server vouches that this customer may buy products with `requires_entitlement`, e.g. because it gave them the plan itself.

## 0.1.7 (2026-12-29)

- Event type `subscription.price_change_reminder`: a week before an increase the customer has not answered. All price change events carry `customer`.

## 0.1.6 (2026-12-29)

- Maintenance release.

## 0.1.5 (2026-12-29)

- Maintenance release.

## 0.1.4 (2026-12-17)

- Products for some customers only, e.g. credit top-ups for Pro: `ProductSummary.requiresEntitlement` and `CustomerInfo.canBuy(package)`. Anyone else gets `409 entitlement_required_to_buy` at the web checkout; check `canBuy` before a store purchase, because Apple and Google sell without asking.

## 0.1.3 (2026-12-10)

- `BillstratoServer.erase` answers `EraseResult` with `renewalsStopped` and `stillRenewing` (`id`, `provider`). It still is the JSON map.
- `CustomerInfo.receipts`: links to the receipt, invoice and invoice PDF of each charge, for a "Download invoice" button.

## 0.1.2 (2026-12-09)

- An example (`example/billstrato_example.dart`): a backend that registers a user, creates a customer session, checks an entitlement and spends credits.

## 0.1.1 (2026-12-09)

- Maintenance release.

## 0.1.0

- First release.
- `BillstratoClient` for apps: customer info with cache and change stream, token refresh, anonymous customers, paywall, web checkout, manage link, promotion codes, referrals, store receipts.
- `BillstratoServer` for Dart backends: customers, sessions, grants, credits, checkout, manage link, erase, simulate, raw `request`.
- Webhooks: `constructEvent`, `verifySignature`, `signPayload`.
- `syncAppStoreReceipt` for StoreKit 1 app receipts, `getPriceChange` / `decidePriceChange` for opt-in price increases.
- `ManageLink.cancelUrl` / `withdrawUrl`: personal one-click cancellation and withdrawal pages.
- `BillstratoServer.decidePriceChange` and `ready`.
- `eventTypes` and event helpers `productIdentifier`, `consentUrl`, `hostedInvoiceUrl`.
- `BillstratoServer.grant` takes `startsAt` and `expiresAt` (scheduled and fixed-end grants).
- `BillstratoServer.customerGrants`, `updateGrant`, `revokeGrant`; comps: `createComp`, `updateComp`, `revokeComp`; credit grants: `createCreditGrant`, `updateCreditGrant`, `revokeCreditGrant`.
- `adjustCredits` / `addCredits` take `expiresAt`: added credits lapse then. `CustomerInfo.expiringCredits`.
- Event type `credits.expired`; event helpers `entitlement`, `delta`, `balance`, `lotId`, `grantId`, `expiresAt`.
