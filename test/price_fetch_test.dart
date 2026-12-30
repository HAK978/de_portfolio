// Fetching prices yourself: it says what it really got, never makes a price
// older, and stops when a market can't be reached.

import 'dart:convert';
import 'dart:io';

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/providers/auth_provider.dart';
import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/price_provider.dart';
import 'package:de_portfolio/providers/storage_provider.dart';
import 'package:de_portfolio/services/storage_service.dart';
import 'package:de_portfolio/utils/errors.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory files;
  setUp(() => files = useTempFiles());

  Future<ProviderContainer> fetch(
    List<CS2Item> inventory,
    http.Client market, {
    StorageNotifier Function()? storage,
  }) async {
    final c = ProviderContainer(overrides: [
      authProvider.overrideWith(FakeAuth.new),
      firestoreServiceProvider.overrideWithValue(FakeFirestore()),
      steamApiServiceProvider.overrideWithValue(FakeSteam(inventory)),
      storageProvider.overrideWith(storage ?? () => FakeStorage([])),
    ]);
    addTearDown(c.dispose);
    c.listen(inventoryProvider, (_, _) {});
    c.read(steamIdProvider.notifier).set(owner);
    await c.read(inventoryProvider.future);
    await http.runWithClient(() async {
      c.read(priceFetchProvider.notifier).fetchPrices();
      await waitFor(() => !c.read(steamFetchInProgressProvider));
      await pumpEventQueue();
    }, () => market);
    return c;
  }

  http.Response price(String value) => http.Response(jsonEncode({'success': true, 'lowest_price': value}), 200);

  test('offline, it says so instead of "items priced"', () async {
    final c = await fetch(
      [for (var i = 0; i < 5; i++) item('Item $i', price: 20)],
      MockClient((_) async => throw http.ClientException('offline')),
    );
    final state = c.read(priceFetchProvider);
    expect(state.error, 'Could not reach Steam. Check your connection and try again.');
    expect(state.isDone, isFalse);
    expect(state.fetched, lessThan(5)); // it doesn't try every item
    expect(c.read(lastOwnFetchProvider), isNull);
  });

  test('counts only the items it found a price for', () async {
    final c = await fetch(
      [item(redline), item(fever)],
      MockClient((r) async => r.url.queryParameters['market_hash_name'] == fever
          ? http.Response('{"success": false}', 500)
          : price(r'$31.50')),
    );
    final state = c.read(priceFetchProvider);
    expect((state.priced, state.total, state.isDone), (1, 2, true));
    expect(c.read(lastOwnFetchProvider), isNotNull);
  });

  test('never brings back a saved price that is older than what you have', () async {
    File('${files.path}/price_cache.json').writeAsStringSync(jsonEncode({
      'timestamp': DateTime.now().subtract(const Duration(minutes: 50)).millisecondsSinceEpoch,
      'prices': {redline: 20.0, fever: 5.0},
    }));
    final serverRun = DateTime.now().subtract(const Duration(minutes: 5));
    final c = await fetch(
      [item(redline, price: 30, pricedAt: serverRun), item(fever, price: 1, pricedAt: serverRun)],
      MockClient((r) async => r.url.queryParameters['market_hash_name'] == fever
          ? http.Response('', 500)
          : price(r'$31.00')),
    );
    final items = {for (final i in c.read(inventoryProvider).value!) i.marketHashName: i};
    expect(items[redline]!.currentPrice, 31); // asked Steam again
    expect(items[fever]!.currentPrice, 1); // no answer, so nothing changes
    expect(items[fever]!.pricedAt, serverRun);
  });

  test('errors read like sentences', () {
    expect(describeError(Exception('Not logged in to Steam.')), 'Not logged in to Steam.');
    expect(describeError(const SocketException('x'), service: 'CSFloat'),
        'Could not reach CSFloat. Check your connection and try again.');
  });

  group('storage units', () {
    test('count only for the account they belong to', () async {
      ProviderContainer signedInAs(String steamId, {String? ownerId}) {
        final c = ProviderContainer(overrides: [
          storageProvider.overrideWith(() => FakeStorage([unit('Cases', [item(fever, price: 2)])], ownerId: ownerId)),
          mainInventoryProvider.overrideWithValue([item(redline, price: 30)]),
        ]);
        addTearDown(c.dispose);
        c.read(steamIdProvider.notifier).set(steamId);
        return c;
      }

      expect(signedInAs(owner, ownerId: owner).read(portfolioValueProvider), 32);
      expect(signedInAs('76561198000000002', ownerId: owner).read(portfolioValueProvider), 30);
      expect(signedInAs(owner).read(portfolioValueProvider), 32); // saved before 1.7.2
    });

    test('the key is only sent over an encrypted connection, or at home', () {
      for (final url in ['https://harshcs2.duckdns.org', 'http://localhost:3456', 'http://192.168.1.5:3456', 'http://10.0.2.2:3456']) {
        expect(isSafeStorageUrl(url), isTrue, reason: url);
      }
      for (final url in ['http://harshcs2.duckdns.org', 'http://10.evil.com', 'http://192.168.1.5.evil.com', 'harshcs2.duckdns.org', 'ftp://x']) {
        expect(isSafeStorageUrl(url), isFalse, reason: url);
      }
    });
  });
}
