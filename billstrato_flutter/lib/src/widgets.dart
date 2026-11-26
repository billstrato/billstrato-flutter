import 'dart:async';

import 'package:billstrato/billstrato.dart';
import 'package:flutter/widgets.dart';

/// Rebuilds whenever the customer's entitlements or credits change.
///
/// ```dart
/// EntitlementBuilder(
///   client: billstrato,
///   entitlement: 'pro',
///   builder: (context, active, customer) => active ? const ProScreen() : const PaywallScreen(),
/// )
/// ```
class EntitlementBuilder extends StatefulWidget {
  final BillstratoClient client;
  final String entitlement;
  final Widget Function(BuildContext context, bool active, CustomerInfo? customer) builder;

  /// Shown until the first answer. Defaults to an empty box.
  final Widget? loading;

  const EntitlementBuilder({super.key, required this.client, required this.entitlement, required this.builder, this.loading});

  @override
  State<EntitlementBuilder> createState() => _EntitlementBuilderState();
}

class _EntitlementBuilderState extends State<EntitlementBuilder> with WidgetsBindingObserver {
  CustomerInfo? _customer;
  bool _loaded = false;
  StreamSubscription<CustomerInfo>? _changes;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _customer = widget.client.cachedCustomer;
    _loaded = _customer != null;
    _changes = widget.client.customerChanges.listen((c) {
      if (mounted) setState(() => _customer = c);
    });
    _refresh(false);
  }

  Future<void> _refresh(bool force) async {
    try {
      final c = await widget.client.getCustomer(forceRefresh: force);
      if (mounted) setState(() => _customer = c);
    } catch (_) {
      // Offline: keep what we have.
    } finally {
      if (mounted && !_loaded) setState(() => _loaded = true);
    }
  }

  // Back from the store, a browser checkout or the settings: ask again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh(true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _changes?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return widget.loading ?? const SizedBox.shrink();
    return widget.builder(context, _customer?.hasEntitlement(widget.entitlement) ?? false, _customer);
  }
}

/// Shows [child] with the entitlement, otherwise [fallback] (your paywall).
class EntitlementGate extends StatelessWidget {
  final BillstratoClient client;
  final String entitlement;
  final Widget child;
  final Widget fallback;
  final Widget? loading;

  const EntitlementGate({super.key, required this.client, required this.entitlement, required this.child, required this.fallback, this.loading});

  @override
  Widget build(BuildContext context) =>
      EntitlementBuilder(client: client, entitlement: entitlement, loading: loading, builder: (context, active, _) => active ? child : fallback);
}
