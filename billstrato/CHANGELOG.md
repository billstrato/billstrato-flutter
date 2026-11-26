## 0.1.0

- First release.
- `BillstratoClient` for apps: customer info with cache and change stream, token refresh, anonymous customers, paywall, web checkout, manage link, promotion codes, referrals, store receipts.
- `BillstratoServer` for Dart backends: customers, sessions, grants, credits, checkout, manage link, erase, simulate, raw `request`.
- Webhooks: `constructEvent`, `verifySignature`, `signPayload`.
- `syncAppStoreReceipt` for StoreKit 1 app receipts, `getPriceChange` / `decidePriceChange` for opt-in price increases.
- `ManageLink.cancelUrl` / `withdrawUrl`: personal one-click cancellation and withdrawal pages.
- `BillstratoServer.decidePriceChange` and `ready`.
- `eventTypes` and event helpers `productIdentifier`, `consentUrl`, `hostedInvoiceUrl`.
