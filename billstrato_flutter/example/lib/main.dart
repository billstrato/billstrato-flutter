// A complete paywall: offerings from Billstrato, purchases in the App Store or Google Play,
// restore, promotion codes and "Manage subscription".
//
// Run with: flutter run --dart-define=BILLSTRATO_PK=pk_test_...
import 'package:billstrato_flutter/billstrato_flutter.dart';
import 'package:flutter/material.dart';

const publishableKey = String.fromEnvironment('BILLSTRATO_PK', defaultValue: 'pk_test_replace_me');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // No login in this example: an anonymous customer, remembered on the device. With your own accounts,
  // pass `customerToken: () => yourApi.billstratoToken()` (your server calls customers/session).
  final purchases = await BillstratoPurchases.configure(publishableKey: publishableKey);
  if (purchases.client.cachedCustomer == null) {
    try {
      await purchases.client.getCustomer();
    } on BillstratoException catch (e) {
      if (e.isAuthentication) await purchases.client.signInAnonymously();
    }
  }
  runApp(MaterialApp(home: Home(purchases: purchases)));
}

class Home extends StatelessWidget {
  final BillstratoPurchases purchases;
  const Home({super.key, required this.purchases});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Billstrato example')),
      body: EntitlementGate(
        client: purchases.client,
        entitlement: 'pro',
        loading: const Center(child: CircularProgressIndicator()),
        fallback: PaywallView(purchases: purchases),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('You have Pro'),
            TextButton(onPressed: () => purchases.manageSubscription(), child: const Text('Manage subscription')),
          ]),
        ),
      ),
    );
  }
}

class PaywallView extends StatefulWidget {
  final BillstratoPurchases purchases;
  const PaywallView({super.key, required this.purchases});

  @override
  State<PaywallView> createState() => _PaywallViewState();
}

class _PaywallViewState extends State<PaywallView> {
  late final Future<Paywall> _paywall = widget.purchases.client.getPaywall(platform: widget.purchases.platform);
  final _code = TextEditingController();
  String? _message;

  Future<void> _buy(Package p, {ResolvedDiscount? discount}) async {
    final r = await widget.purchases.purchase(p, discount: discount);
    setState(() => _message = switch (r.outcome) {
          PurchaseOutcome.purchased => 'Thank you!',
          PurchaseOutcome.pending => 'Waiting for the store to confirm.',
          PurchaseOutcome.canceled => null,
          PurchaseOutcome.failed => 'That did not work: ${r.error}',
        });
  }

  Future<void> _redeem(Package p) async {
    try {
      final d = await widget.purchases.client.resolveDiscount(_code.text.trim(), platform: widget.purchases.platform, storeProductId: p.storeProductId(widget.purchases.platform));
      switch (d) {
        case AppleOfferCode():
          await widget.purchases.redeemOfferCode(d);
        case GoogleOffer() || ApplePromotionalOffer():
          await _buy(p, discount: d);
        case CheckoutDiscount():
          setState(() => _message = 'This code works in the web checkout.');
      }
    } on BillstratoException catch (e) {
      setState(() => _message = e.code == 'discount_not_found' ? 'Unknown code' : e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Paywall>(
      future: _paywall,
      builder: (context, snap) {
        final offering = snap.data?.current;
        if (offering == null) return Center(child: Text(snap.hasError ? '${snap.error}' : 'Loading…'));
        return ListView(padding: const EdgeInsets.all(16), children: [
          for (final p in offering.packages)
            Card(
              child: ListTile(
                title: Text(p.product.name),
                subtitle: Text('${(p.amountMinor / 100).toStringAsFixed(2)} ${p.currency}${p.interval.isEmpty ? '' : ' / ${p.interval}'}'
                    '${p.trialDays > 0 ? ' · ${p.trialDays} days free' : ''}'),
                trailing: FilledButton(onPressed: () => _buy(p), child: const Text('Buy')),
              ),
            ),
          const SizedBox(height: 16),
          TextField(controller: _code, decoration: const InputDecoration(labelText: 'Promotion code')),
          TextButton(onPressed: () => _redeem(offering.packages.first), child: const Text('Redeem')),
          TextButton(onPressed: () => widget.purchases.restore(), child: const Text('Restore purchases')),
          if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
        ]);
      },
    );
  }
}
