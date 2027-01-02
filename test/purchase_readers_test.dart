// Reading what the user bought on Steam and CSFloat.

import 'dart:convert';

import 'package:de_portfolio/models/purchase.dart';
import 'package:de_portfolio/services/csfloat_service.dart';
import 'package:de_portfolio/services/past_exchange_rates.dart';
import 'package:de_portfolio/services/purchase_readers.dart';
import 'package:de_portfolio/services/steam_market_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

/// Noon UTC on [day] of January 2026, in seconds.
int noon(int day) => DateTime.utc(2026, 1, day, 12).millisecondsSinceEpoch ~/ 1000;

/// A line of Steam's market history, in the form its history page gets.
Map<String, Object?> entry(
  int day, {
  int type = 4,
  String name = fever,
  Object? paid = '100',
  Object? fee = '15',
  Object? tax = '0',
  Object? currency = '2001',
  int appId = 730,
  Map<String, Object?> payment = const {},
  Map<String, Object?> copy = const {'appid': 730},
}) =>
    {
      'event_type': type,
      'time_event': noon(day) * 1000,
      'time_listing': noon(day) * 1000 - 5000,
      'listing': {'listingid': '$day$name', 'asset': copy},
      'purchase': {'paid_amount': paid, 'paid_fee': fee, 'added_tax': tax, 'currencyid': currency, ...payment},
      'description': {'appid': appId, 'name': name, 'market_hash_name': name},
    };

/// Steam's history of [entries], newest first. Turns down the requests whose
/// number (from 1) is in [busy].
class FakeHistory extends SteamMarketService {
  FakeHistory(this.entries, {this.busy = const {}, this.pageLimit = 100});

  List<Map<String, Object?>> entries;
  Set<int> busy;
  final int pageLimit;
  final starts = <int>[];

  @override
  Future<Object?> askAsUser(String question, List<Object?> about) async {
    expect(question, 'QueryMyHistory');
    final [start as int, count as int] = about;
    starts.add(start);
    if (busy.contains(starts.length)) return {'eResult': 10, 'rgItems': <Object?>[]};
    return {
      'eResult': 1,
      'cTotal': entries.length,
      'rgItems': entries.skip(start).take(count < pageLimit ? count : pageLimit).toList(),
    };
  }
}

void main() {
  final rates = PastExchangeRates(
    client: MockClient((request) async {
      expect(request.url.host, 'api.frankfurter.dev');
      expect(request.url.path, startsWith('/v1/2013-08-01..'));
      if (request.url.queryParameters['symbols'] != 'INR') return http.Response('not found', 404);
      return http.Response(
          jsonEncode({
            'rates': {
              '2026-01-02': {'INR': 80},
              '2026-01-09': {'INR': 92},
            },
          }),
          200);
    }),
  );

  SteamPurchaseReader steam(SteamMarketService market) =>
      SteamPurchaseReader(market: market, rates: rates, pause: Duration.zero, longPause: Duration.zero);

  Future<List<Purchase>> purchasesIn(List<Map<String, Object?>> entries) async =>
      [await for (final page in steam(FakeHistory(entries)).read()) ...page.purchases];

  group('Steam', () {
    test('counts the price with its fee and tax', () async {
      final purchase = (await purchasesIn([entry(5, paid: '1000', fee: '150', tax: '83')])).single;
      expect(purchase.name, fever);
      expect(purchase.price, 12.33);
      expect(purchase.at.toUtc(), DateTime.utc(2026, 1, 5, 12));
      expect(purchase.source, PurchaseSource.steam);
      expect((purchase.quantity, purchase.float), (1, null));
    });

    test('reads numbers and times in either form', () async {
      final purchase = (await purchasesIn([
        {...entry(5, paid: 1000, fee: 150, tax: null, currency: 1), 'event_type': '4', 'time_event': noon(5)},
      ])).single;
      expect(purchase.price, 11.5);
      expect(purchase.at.toUtc(), DateTime.utc(2026, 1, 5, 12));
    });

    test('leaves out sales, other games and failed purchases', () async {
      expect(
          await purchasesIn([
            entry(5, type: 3),
            entry(5, appId: 753),
            entry(5, payment: {'failed': 1}),
            entry(5, payment: {'needs_rollback': 1}),
            entry(5, paid: '0', fee: '0'),
            {'event_type': 4},
          ]),
          isEmpty);
    });

    test('uses the exchange rate of the day, or of the last working day before it', () async {
      final purchases = await purchasesIn([
        entry(9, paid: '9200', fee: '0', currency: '2024'),
        entry(4, paid: '8000', fee: '0', currency: '2024'), // a Sunday; the last rate is from Friday
      ]);
      expect(purchases.map((p) => p.price), [1, 1]);
    });

    test('says how many it couldn\'t convert', () async {
      final page = await steam(FakeHistory([
        entry(9, currency: '2005'), // roubles have no rate anymore
        entry(8, currency: '2099'), // unknown
        entry(7),
      ])).read().single;
      expect(page.purchases, hasLength(1));
      expect(page.unconverted, 2);
    });

    test('takes the float and the amount if Steam gives them', () async {
      final purchases = await purchasesIn([
        entry(9, name: redline, copy: {
          'asset_properties': [
            {'propertyid': 1, 'int_value': '410'},
            {'propertyid': 2, 'float_value': '0.295409947633743286'},
          ],
        }),
        entry(8, paid: '300', fee: '0', copy: {'amount': '3'}),
      ]);
      expect(purchases.first.float, closeTo(0.2954099, 1e-7));
      expect((purchases.last.quantity, purchases.last.price), (3, 1));
    });

    test('reads page after page', () async {
      final history = FakeHistory([for (var day = 28; day > 0; day--) entry(day)], pageLimit: 10);
      final pages = await steam(history).read().toList();
      expect(history.starts, [0, 10, 20]);
      expect([for (final page in pages) (page.read, page.total, page.unread)], [(10, 28, 18), (20, 28, 8), (28, 28, 0)]);
      expect({for (final page in pages) for (final p in page.purchases) p.id}, hasLength(28));
    });

    test('waits when Steam is busy, and gives up after a few tries', () async {
      final history = FakeHistory([entry(2), entry(1)], busy: {1, 2});
      final pages = await steam(history).read().toList();
      expect([for (final page in pages) page.isWaiting], [true, true, false]);

      final never = FakeHistory([entry(1)], busy: {1, 2, 3, 4, 5});
      await expectLater(steam(never).read().toList(), throwsA(isA<SteamBusyException>()));
      expect(never.starts, hasLength(4));
    });

    test('only reads what\'s new', () async {
      final history = FakeHistory([for (var day = 28; day > 0; day--) entry(day)], pageLimit: 10);
      final pages = await steam(history).read(until: DateTime.utc(2026, 1, 24, 12)).toList();
      expect(history.starts, [0]);
      expect((pages.single.caughtUp, pages.single.unread), (true, 0));
    });

    test('also continues with the oldest part that was left last time', () async {
      // Days 24 to 15 are known. Since then 4 were added, and 14 are still unread.
      final history = FakeHistory([for (var day = 28; day > 0; day--) entry(day)], pageLimit: 10);
      final pages = await steam(history).read(until: DateTime.utc(2026, 1, 24, 12), unread: 14).toList();
      expect(history.starts, [0, 14, 24]);
      expect([for (final page in pages) page.unread], [14, 4, 0]);
    });

    test('says when what\'s new isn\'t all in yet', () async {
      final history =
          FakeHistory([for (var day = 28; day > 0; day--) entry(day)], pageLimit: 10, busy: {2, 3, 4, 5});
      final pages = <PurchasePage>[];
      await expectLater(
          steam(history).read(until: DateTime.utc(2026, 1, 2)).forEach(pages.add), throwsA(isA<SteamBusyException>()));
      expect([for (final page in pages) page.caughtUp], everyElement(isFalse));
    });

    test('an empty history is fine', () async {
      final page = await steam(FakeHistory([])).read().single;
      expect((page.purchases.length, page.total, page.unread), (0, 0, 0));
    });
  });

  group('asking as the user', () {
    Future<Object?> ask({required Map<String, int> answers, required Future<String?> Function(String?) login}) =>
        SteamMarketService(
          login: ({refused}) => login(refused),
          client: MockClient((request) async {
            final status = answers[request.headers['Cookie']?.split('=').last] ?? 500;
            return http.Response('{"data":"ok"}', status);
          }),
        ).askAsUser('Question', []);

    test('renews a login Steam turned down', () async {
      expect(await ask(answers: {'old': 401, 'new': 200}, login: (refused) async => refused == null ? 'old' : 'new'), 'ok');
    });

    test('asks to sign in again if that doesn\'t help', () async {
      for (final login in <Future<String?> Function(String?)>[
        (_) async => null,
        (_) async => 'old',
        (refused) async => refused == null ? 'old' : null,
      ]) {
        await expectLater(ask(answers: {'old': 401}, login: login), throwsA(isA<SteamSignInException>()));
      }
    });
  });

  group('CSFloat', () {
    Map<String, Object?> trade(int id, {String name = redline, int price = 1234, Object? float = 0.2954099476337433}) => {
          'id': '$id',
          'created_at': '2026-01-05T12:00:00.123456Z',
          'state': 'verified',
          'contract': {
            'price': price,
            'item': {'asset_id': '1', 'market_hash_name': name, 'float_value': ?float, 'paint_seed': 827},
          },
        };

    Future<List<PurchasePage>> read(List<http.Response> answers, {String? key = 'key', List<Uri>? asked}) =>
        CsfloatPurchaseReader(
          apiKey: key,
          pause: Duration.zero,
          client: MockClient((request) async {
            expect(request.headers['Authorization'], key);
            asked?.add(request.url);
            return answers.removeAt(0);
          }),
        ).read().toList();
    http.Response page(List<Object?> trades, {int? count}) =>
        http.Response(jsonEncode({'trades': trades, 'count': ?count}), 200);

    test('reads the price, date and float', () async {
      final asked = <Uri>[];
      final purchase = (await read([page([trade(7)], count: 1)], asked: asked)).single.purchases.single;
      expect((purchase.id, purchase.name, purchase.price), ('7', redline, 12.34));
      expect(purchase.at.toUtc(), DateTime.utc(2026, 1, 5, 12, 0, 0, 123, 456));
      expect(purchase.float, 0.2954099476337433);
      expect(asked.single.queryParameters,
          {'role': 'buyer', 'state': 'pending,verified', 'limit': '100', 'page': '0'});
    });

    test('items without a float have none', () async {
      final purchases = (await read([page([trade(1, float: 0), trade(2, float: null)])])).single.purchases;
      expect(purchases.map((p) => p.float), [null, null]);
    });

    test('reads page after page, and skips trades it can\'t read', () async {
      final pages = await read([
        page([for (var i = 0; i < 100; i++) trade(i)], count: 102),
        page([{'id': '100'}, trade(101)], count: 102),
      ]);
      expect([for (final page in pages) (page.read, page.total)], [(100, 102), (102, 102)]);
      expect({for (final page in pages) for (final p in page.purchases) p.id}, hasLength(101));
    });

    test('someone who never bought anything has no trades', () async {
      expect((await read([http.Response('{"trades":null,"count":0}', 200)])).single.purchases, isEmpty);
    });

    test('says what went wrong', () async {
      await expectLater(read([], key: null), throwsA(isA<CsfloatKeyException>()));
      await expectLater(read([http.Response('{"code":27}', 401)]), throwsA(isA<CsfloatKeyException>()));
      for (final answer in [http.Response('', 429), http.Response('', 500), http.Response('[]', 200)]) {
        await expectLater(read([answer]), throwsFormatException);
      }
    });
  });

  group('past exchange rates', () {
    test('are asked for once per currency, and again after a failure', () async {
      var requests = 0;
      var isDown = true;
      final rates = PastExchangeRates(client: MockClient((_) async {
        requests++;
        return isDown
            ? http.Response('', 503)
            : http.Response('{"rates":{"2026-01-02":{"INR":80}}}', 200);
      }));
      final day = DateTime.utc(2026, 1, 2);
      await expectLater(rates.unitsPerUsd('INR', day), throwsFormatException);
      isDown = false;
      expect(await Future.wait([rates.unitsPerUsd('INR', day), rates.unitsPerUsd('INR', day)]), [80, 80]);
      expect(requests, 2);
      expect(await rates.unitsPerUsd('USD', day), 1);
      expect(await rates.unitsPerUsd('INR', DateTime.utc(2025)), isNull); // before the first one
      expect(requests, 2);
    });
  });
}
