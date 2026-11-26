// Runs against a real Billstrato API (sandbox):
//   python ../../scripts/setup_test_project.py > ../../.test-env.json
//   BILLSTRATO_TEST_ENV=../../.test-env.json dart test test/integration_test.dart
@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:billstrato/billstrato.dart';
import 'package:test/test.dart';

/// A fresh grant can take a few milliseconds to count: the API and the database clocks differ slightly.
Future<bool> eventually(Future<bool> Function() check) async {
  for (var i = 0; i < 20; i++) {
    if (await check()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return false;
}

void main() {
  final path = Platform.environment['BILLSTRATO_TEST_ENV'];
  final env = path == null ? null : (jsonDecode(File(path).readAsStringSync()) as Map);
  final skip = env == null ? 'BILLSTRATO_TEST_ENV is not set' : null;
  final options = BillstratoOptions(baseUrl: '${env?['api'] ?? defaultBaseUrl}');
  final run = Random().nextInt(1 << 30).toRadixString(36);
  final user = 'sdk_dart_$run';

  late BillstratoServer server;
  setUpAll(() {
    if (env != null) server = BillstratoServer('${env['secret_key']}', options: options);
  });

  test('server: catalog, grant, credits', () async {
    await server.request('POST', '/catalog/entitlements/upsert', body: {'identifier': 'pro', 'display_name': 'Pro'}, retrySafe: true);
    await server.request('POST', '/catalog/entitlements/upsert', body: {'identifier': 'coins', 'display_name': 'Coins', 'kind': 'credits'}, retrySafe: true);
    expect(await server.hasEntitlement(user, 'pro'), isFalse);
    await server.upsertCustomer(user, email: '$user@example.com');
    await server.grant(user, 'pro', days: 2);
    expect(await eventually(() => server.hasEntitlement(user, 'pro')), isTrue);
    expect((await server.addCredits(user, 'coins', 40, idempotencyKey: 'bonus-$run')).balance, 40);
    expect((await server.addCredits(user, 'coins', 40, idempotencyKey: 'bonus-$run')).replayed, isTrue);
    try {
      await server.consumeCredits(user, 'coins', 400, idempotencyKey: 'big-$run');
      fail('should be refused');
    } on BillstratoException catch (e) {
      expect(e.code, 'insufficient_credits');
    }
  }, skip: skip);

  test('app: the same customer through a session token', () async {
    final session = await server.createSession(user, ttlMinutes: 5);
    final app = BillstratoClient(publishableKey: '${env!['publishable_key']}', customerToken: () async => session.token, options: options);
    expect(await eventually(() => app.hasEntitlement('pro', forceRefresh: true)), isTrue);
    expect(await app.credits('coins'), 40);
    final paywall = await app.getPaywall(platform: 'ios');
    expect(paywall.offerings, isA<List<Offering>>());
    final r = await app.attributeReferral(installReferrer: 'utm_source=google-play&utm_medium=organic');
    expect(r.attributed, isFalse);
    final link = await app.manageLink(returnUrl: 'https://app.example/account');
    expect(link.url, contains('/p/manage/'));
    await app.close();
  }, skip: skip);

  test('app: anonymous customer', () async {
    final app = BillstratoClient(publishableKey: '${env!['publishable_key']}', options: options);
    final who = await app.signInAnonymously(locale: 'de');
    expect(who.appUserId, startsWith(r'$anon:'));
    expect(await app.hasEntitlement('pro'), isFalse);
    await app.close();
  }, skip: skip);

  test('server: a played purchase shows up, then erase', () async {
    final buyer = '${user}_buyer';
    await server.request('POST', '/catalog/products/upsert',
        body: {
          'identifier': 'pro_monthly',
          'name': 'Pro',
          'kind': 'subscription',
          'entitlements': [
            {'identifier': 'pro'}
          ],
          'prices': [
            {'currency': 'EUR', 'amount_minor': 999, 'interval': 'month'}
          ],
        },
        retrySafe: true);
    await server.simulate('subscription_started', appUserId: buyer, productIdentifier: 'pro_monthly');
    expect(await eventually(() => server.hasEntitlement(buyer, 'pro')), isTrue);
    final info = await server.customerInfo(buyer);
    expect(info.subscriptions.first.status, 'active');
    await server.erase(buyer, force: true);
  }, skip: skip);
}
