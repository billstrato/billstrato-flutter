// A backend that gives an app access to Billstrato: it registers the user,
// hands the app a customer session, checks an entitlement and spends credits.
// Run with BILLSTRATO_SECRET_KEY set to a sandbox secret key (sk_test_...).
//
// Apps use BillstratoClient with a publishable key instead; see the README.
import 'dart:io';

import 'package:billstrato/billstrato.dart';

Future<void> main() async {
  final billstrato = BillstratoServer(Platform.environment['BILLSTRATO_SECRET_KEY']!);
  const userId = 'user_42';

  await billstrato.upsertCustomer(userId, email: 'ada@example.com');

  // The app signs in to Billstrato with this token (BillstratoClient.customerToken).
  final session = await billstrato.createSession(userId);
  print('session for ${session.appUserId}, valid until ${session.expiresAt}');

  if (await billstrato.hasEntitlement(userId, 'pro')) {
    final spent = await billstrato.consumeCredits(userId, 'coins', 5, idempotencyKey: 'render-1');
    print('5 coins spent, ${spent.balance} left');
  } else {
    final link = await billstrato.manageLink(userId, returnUrl: 'https://app.example/account');
    print('not subscribed; manage or upgrade at ${link.url}');
  }
}
