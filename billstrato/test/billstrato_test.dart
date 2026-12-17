import 'dart:convert';

import 'package:billstrato/billstrato.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

typedef Answer = ({int status, Object? body, Map<String, String> headers});

/// A client that answers from a list and records the requests.
({MockClient client, List<http.Request> seen}) fake(List<Object> answers) {
  final seen = <http.Request>[];
  final client = MockClient((req) async {
    seen.add(req);
    final a = answers.removeAt(0);
    if (a is Exception) throw a;
    final r = a as Answer;
    return http.Response(r.body == null ? '' : jsonEncode(r.body), r.status, headers: {'content-type': 'application/json', ...r.headers});
  });
  return (client: client, seen: seen);
}

Answer ok(Object? body) => (status: 200, body: body, headers: const {});
Answer err(int status, String code, [Map<String, String> headers = const {}]) => (status: status, body: {'error': 'nope', 'error_code': code}, headers: headers);

Map<String, Object?> customer({bool pro = false, int coins = 0}) => {
      'result': {
        'customer': {'id': 'c', 'app_user_id': 'u', 'is_anonymous': false},
        'entitlements': pro
            ? {
                'pro': {'identifier': 'pro', 'active': true, 'source': 'subscription', 'since': '2026-01-01T00:00:00Z', 'expires_at': null}
              }
            : {},
        'credits': {'coins': coins},
        'subscriptions': [],
        'orders': [],
        'generated_at': '2026-01-01T00:00:00Z',
      }
    };

void main() {
  group('server client', () {
    test('refuses publishable keys', () {
      expect(() => BillstratoServer('pk_test_x'), throwsArgumentError);
    });

    test('erase names the subscriptions and stays a map', () async {
      final f = fake([
        ok({
          'result': {
            'erased': true,
            'customer_id': 'c1',
            'renewals_stopped': [
              {'id': 's1', 'provider': 'stripe'}
            ],
            'still_renewing': [
              {'id': 's2', 'provider': 'app_store'}
            ],
          }
        })
      ]);
      final r = await BillstratoServer('sk_test_x', options: BillstratoOptions(httpClient: f.client)).erase('u', force: true);
      expect(r.erased, isTrue);
      expect(r.renewalsStopped.single, (id: 's1', provider: 'stripe'));
      expect(r.stillRenewing.single.provider, 'app_store');
      expect(r['customer_id'], 'c1');
    });

    test('customer info carries receipts', () {
      final info = CustomerInfo.fromJson({
        'customer': {'id': 'c'},
        'receipts': [
          {
            'id': 't1',
            'provider': 'stripe',
            'amount_minor': 999,
            'currency': 'EUR',
            'status': 'succeeded',
            'occurred_at': '2026-12-01T10:00:00Z',
            'receipt_url': 'https://pay.example/r',
            'invoice_url': '',
            'invoice_pdf': ''
          }
        ],
      });
      expect(info.receipts.single.receiptUrl, 'https://pay.example/r');
      expect(info.receipts.single.invoiceUrl, isNull);
      expect(info.receipts.single.amountMinor, 999);
    });

    test('sends the key, unwraps result, strips the code prefix', () async {
      final f = fake([
        ok(customer(pro: true)),
        err(402, 'billstrato.insufficient_credits', {'x-request-id': 'req_1'})
      ]);
      final b = BillstratoServer('sk_test_x', options: BillstratoOptions(httpClient: f.client, baseUrl: 'https://api.example/api/v1'));
      final info = await b.customerInfo('u 1');
      expect(info.hasEntitlement('pro'), isTrue);
      expect(f.seen[0].url.toString(), 'https://api.example/api/v1/customers/info?app_user_id=u+1');
      expect(f.seen[0].headers['Authorization'], 'Bearer sk_test_x');
      try {
        await b.consumeCredits('u', 'coins', 500, idempotencyKey: 'k');
        fail('no error');
      } on BillstratoException catch (e) {
        expect(e.code, 'insufficient_credits');
        expect(e.isPaymentRequired, isTrue);
        expect(e.requestId, 'req_1');
      }
      expect(jsonDecode(f.seen[1].body), {'app_user_id': 'u', 'entitlement': 'coins', 'delta': -500, 'idempotency_key_body': 'k'});
    });

    test('hasEntitlement is false for unknown customers', () async {
      final f = fake([err(404, 'billstrato.customer_not_found')]);
      expect(await BillstratoServer('sk_test_x', options: BillstratoOptions(httpClient: f.client)).hasEntitlement('nobody', 'pro'), isFalse);
    });

    test('retries safe calls with the same idempotency key, not unsafe ones', () async {
      final f = fake([
        http.ClientException('down'),
        err(502, 'bad_gateway'),
        ok({
          'result': {'id': 'co', 'url': 'https://pay.example'}
        })
      ]);
      final b = BillstratoServer('sk_test_x', options: BillstratoOptions(httpClient: f.client));
      final co = await b.createCheckout('u',
          items: [
            {'price_uuid': 'p'}
          ],
          successUrl: 'https://a/ok',
          cancelUrl: 'https://a/no');
      expect(co.url, 'https://pay.example');
      expect(f.seen.map((r) => r.headers['Idempotency-Key']).toSet().length, 1);
      final g = fake([err(500, 'boom')]);
      await expectLater(BillstratoServer('sk_test_x', options: BillstratoOptions(httpClient: g.client)).simulate('x'), throwsA(isA<BillstratoException>()));
      expect(g.seen.length, 1);
    });

    test('sends grant periods, comps and credit grants', () async {
      final f = fake([
        ok({
          'result': {'id': 'g1', 'entitlement': 'pro', 'status': 'scheduled'}
        }),
        ok({
          'result': {'id': 'c1', 'product': 'pro_monthly'}
        }),
        ok({
          'result': {'id': 'cg1', 'mode': 'top_up'}
        }),
        ok({
          'result': {'id': 'cg1', 'entitlement': 'coins', 'revoked': true}
        }),
        ok({
          'result': {
            'customer': {'id': 'c', 'app_user_id': 'u'},
            'grants': [],
            'comps': [],
            'credit_grants': [],
            'expiring_credits': []
          }
        }),
        ok({
          'result': {'entitlement': 'coins', 'balance': 10, 'replayed': false}
        }),
      ]);
      final b = BillstratoServer('sk_test_x', options: BillstratoOptions(httpClient: f.client));
      final g = await b.grant('u', 'pro', startsAt: DateTime.utc(2027, 1, 1), expiresAt: DateTime.utc(2027, 2, 1));
      expect(g['status'], 'scheduled');
      expect(jsonDecode(f.seen[0].body), {'app_user_id': 'u', 'entitlement': 'pro', 'starts_at': '2027-01-01T00:00:00.000Z', 'expires_at': '2027-02-01T00:00:00.000Z'});
      expect(f.seen[0].headers['Idempotency-Key'], isNotNull);
      await b.createComp('u', product: 'pro_monthly');
      expect(f.seen[1].url.path, endsWith('/customers/comps/create'));
      expect(f.seen[1].headers['Idempotency-Key'], isNotNull);
      expect(jsonDecode(f.seen[1].body), {'app_user_id': 'u', 'product': 'pro_monthly'});
      await b.createCreditGrant('u', 'coins', 100, interval: 'month', mode: 'top_up', expiresAfter: 'period');
      expect(jsonDecode(f.seen[2].body), {'app_user_id': 'u', 'entitlement': 'coins', 'amount': 100, 'interval': 'month', 'mode': 'top_up', 'expires_after': 'period'});
      expect((await b.revokeCreditGrant('cg1'))['revoked'], isTrue);
      expect(jsonDecode(f.seen[3].body), {'credit_grant_uuid': 'cg1'});
      await b.customerGrants('u');
      expect(f.seen[4].url.query, 'app_user_id=u');
      await b.addCredits('u', 'coins', 10, idempotencyKey: 'bonus-1', expiresAt: DateTime.utc(2027, 3, 1));
      expect(jsonDecode(f.seen[5].body)['expires_at'], '2027-03-01T00:00:00.000Z');
      expect(() => b.createComp('u'), throwsArgumentError);
    });
  });

  group('app client', () {
    test('refuses secret keys', () {
      expect(() => BillstratoClient(publishableKey: 'sk_test_x'), throwsArgumentError);
    });

    test('caches, shares one request and streams changes only', () async {
      final f = fake([ok(customer()), ok(customer()), ok(customer(pro: true, coins: 3))]);
      final c = BillstratoClient(publishableKey: 'pk_test_x', customerToken: () async => 'cst_1', options: BillstratoOptions(httpClient: f.client));
      final changes = <bool>[];
      final sub = c.customerChanges.listen((i) => changes.add(i.hasEntitlement('pro')));
      final both = await Future.wait([c.hasEntitlement('pro'), c.credits('coins')]);
      expect(both, [false, 0]);
      expect(f.seen.length, 1);
      expect(f.seen[0].headers['X-Billstrato-Key'], 'pk_test_x');
      expect(f.seen[0].headers['X-Billstrato-Customer'], 'cst_1');
      await c.getCustomer(forceRefresh: true);
      await c.getCustomer(forceRefresh: true);
      await Future<void>.delayed(Duration.zero);
      expect(changes, [false, true]);
      await sub.cancel();
    });

    test('fetches a fresh token once when the old one expired', () async {
      final f = fake([err(401, 'billstrato.invalid_customer_token'), ok(customer(pro: true))]);
      var n = 0;
      final c = BillstratoClient(publishableKey: 'pk_test_x', customerToken: () async => 'cst_${++n}', options: BillstratoOptions(httpClient: f.client));
      expect(await c.hasEntitlement('pro'), isTrue);
      expect(f.seen.map((r) => r.headers['X-Billstrato-Customer']), ['cst_1', 'cst_2']);
    });

    test('remembers an anonymous customer in the token store', () async {
      final store = MemoryTokenStore();
      final f = fake([
        ok({
          'result': {
            'token': 'cst_anon',
            'customer': {'id': 'c', 'app_user_id': r'$anon:1'}
          }
        }),
        ok(customer())
      ]);
      final c = BillstratoClient(publishableKey: 'pk_test_abcdefgh', tokenStore: store, options: BillstratoOptions(httpClient: f.client));
      final who = await c.signInAnonymously();
      expect(who.appUserId, startsWith(r'$anon:'));
      final again = BillstratoClient(publishableKey: 'pk_test_abcdefgh', tokenStore: store, options: BillstratoOptions(httpClient: f.client));
      await again.getCustomer();
      expect(f.seen[1].headers['X-Billstrato-Customer'], 'cst_anon');
    });

    test('parses the paywall and resolved discounts', () async {
      final f = fake([
        ok({
          'result': {
            'checkout_providers': ['stripe'],
            'offerings': [
              {
                'identifier': 'default',
                'is_default': true,
                'name': 'D',
                'metadata': {},
                'packages': [
                  {
                    'identifier': 'monthly',
                    'price_id': 'p1',
                    'amount_minor': 999,
                    'currency': 'EUR',
                    'interval': 'month',
                    'product': {'id': 'x', 'identifier': 'pro', 'name': 'Pro', 'kind': 'subscription'},
                    'store_ids': {'app_store': 'pro.monthly'}
                  }
                ]
              }
            ]
          }
        }),
        ok({
          'result': {'kind': 'google_offer', 'code': 'FRIENDS', 'store_product_id': 'pro', 'offer_id': 'free-month', 'base_plan_id': 'monthly'}
        }),
      ]);
      final c = BillstratoClient(publishableKey: 'pk_test_x', customerToken: () async => 't', options: BillstratoOptions(httpClient: f.client));
      final paywall = await c.getPaywall(platform: 'ios');
      expect(paywall.current!.packages.single.storeProductId('ios'), 'pro.monthly');
      expect(paywall.current!.packages.single.isSubscription, isTrue);
      expect(paywall.current!.packages.single.product.requiresEntitlement, '');
      final d = await c.resolveDiscount('FRIENDS', platform: 'android');
      expect(d, isA<GoogleOffer>().having((g) => g.offerId, 'offerId', 'free-month'));
    });
  });

  test('a product can be for holders of an entitlement only', () {
    Package pack(String? requires) => Package.fromJson({
          'identifier': 'topup',
          'price_id': 'p2',
          'product': {'id': 'x', 'identifier': 'coins_500', 'name': '500 coins', 'kind': 'consumable', 'requires_entitlement': requires}
        });
    CustomerInfo customer(Map<String, Object?> entitlements) => CustomerInfo.fromJson({
          'customer': {'id': 'c', 'app_user_id': 'u'},
          'entitlements': entitlements
        });
    final free = customer({});
    final pro = customer({
      'pro': {'identifier': 'pro', 'active': true}
    });
    final lapsed = customer({
      'pro': {'identifier': 'pro', 'active': false}
    });
    expect(free.canBuy(pack('pro')), isFalse);
    expect(lapsed.canBuy(pack('pro')), isFalse);
    expect(pro.canBuy(pack('pro')), isTrue);
    expect(free.canBuy(pack('')), isTrue);
    expect(free.canBuy(pack(null)), isTrue, reason: 'an API without the field');
  });

  group('webhooks', () {
    const body = '{"id":"ev_1","type":"customer.entitlements_changed","data":{"customer":{"id":"c","app_user_id":"u"},"active":["pro"]}}';
    final now = DateTime.fromMillisecondsSinceEpoch(1795000000 * 1000);

    test('signs like the server', () {
      expect(signPayload(utf8.encode(body), 'whsec_test', timestamp: 1795000000), 't=1795000000,v1=c19e1f246bc1a4395b73b239e16fc842bc6783be3a3cba1370655eee536cebfa');
    });

    test('verifies, parses and rejects', () {
      final header = signPayload(utf8.encode(body), 'whsec_test', timestamp: 1795000000);
      final ev = constructEvent(utf8.encode(body), header, ['other', 'whsec_test'], now: now);
      expect(ev.type, 'customer.entitlements_changed');
      expect(ev.appUserId, 'u');
      expect(ev.activeEntitlements, ['pro']);
      String code(void Function() f) {
        try {
          f();
          return 'ok';
        } on SignatureVerificationException catch (e) {
          return e.code;
        }
      }

      expect(code(() => verifySignature(utf8.encode('$body '), header, ['whsec_test'], now: now)), 'signature_mismatch');
      expect(code(() => verifySignature(utf8.encode(body), header, ['whsec_test'], now: now.add(const Duration(minutes: 6)))), 'signature_expired');
      expect(code(() => verifySignature(utf8.encode(body), null, ['whsec_test'], now: now)), 'signature_missing');
    });

    test('credits.expired', () {
      expect(eventTypes, contains('credits.expired'));
      final ev = BillstratoEvent.fromJson({
        'id': 'e',
        'type': 'credits.expired',
        'data': {
          'customer': {'id': 'c', 'app_user_id': 'u'},
          'entitlement': 'coins',
          'delta': -5,
          'balance': 10,
          'reason': 'expired',
          'lot_id': 'l1'
        }
      });
      expect([ev.entitlement, ev.delta, ev.balance, ev.lotId], ['coins', -5, 10, 'l1']);
    });
  });
}
