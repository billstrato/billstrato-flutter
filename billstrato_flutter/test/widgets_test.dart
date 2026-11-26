import 'dart:convert';

import 'package:billstrato_flutter/billstrato_flutter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object?> customer(bool pro) => {
      'result': {
        'customer': {'id': 'c', 'app_user_id': 'u'},
        'entitlements': pro ? {'pro': {'identifier': 'pro', 'active': true, 'source': 'subscription'}} : {},
        'credits': {},
        'subscriptions': [],
        'orders': [],
      }
    };

void main() {
  testWidgets('EntitlementGate shows the paywall, then the feature once the customer owns it', (tester) async {
    final answers = [customer(false), customer(true)];
    final client = BillstratoClient(
      publishableKey: 'pk_test_x',
      customerToken: () async => 'cst',
      options: BillstratoOptions(httpClient: MockClient((_) async => http.Response(jsonEncode(answers.removeAt(0)), 200))),
    );
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: EntitlementGate(client: client, entitlement: 'pro', fallback: const Text('paywall'), loading: const Text('…'), child: const Text('pro feature')),
    ));
    expect(find.text('…'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('paywall'), findsOneWidget);

    // A purchase elsewhere: the next read sees it and the gate opens.
    await tester.runAsync(() => client.getCustomer(forceRefresh: true));
    await tester.pump();
    expect(find.text('pro feature'), findsOneWidget);
  });
}
