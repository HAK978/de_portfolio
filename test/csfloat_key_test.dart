// A missing or refused CSFloat API key used to look like "no listings": the
// fetch went through every item and finished without a word. It has to stop
// and say so.

import 'dart:convert';
import 'dart:io';

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/models/storage_unit.dart';
import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/price_provider.dart';
import 'package:de_portfolio/providers/search_prices_provider.dart';
import 'package:de_portfolio/providers/storage_provider.dart';
import 'package:de_portfolio/screens/search/search_screen.dart';
import 'package:de_portfolio/screens/storage/storage_screen.dart';
import 'package:de_portfolio/services/csfloat_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const redline = 'AK-47 | Redline (Field-Tested)';
const fever = 'Fever Case';

CS2Item item(String name) => CS2Item(
      id: name,
      name: name,
      weaponType: 'Rifle',
      skinName: '',
      wear: null,
      rarity: 'Classified',
      rarityColor: '#d32ce6',
      currentPrice: 1,
      imageUrl: '',
      marketHashName: name,
    );

class FakeInventory extends InventoryNotifier {
  @override
  Future<List<CS2Item>> build() async => [item(redline), item(fever)];
}

class FakeStorage extends StorageNotifier {
  @override
  StorageState build() => StorageState(units: [
        const StorageUnit(id: '42', name: 'Cases', itemCount: 1, totalValue: 0, items: []).withItems([item(fever)]),
      ]);
}

class RejectedStorage extends FakeStorage {
  @override
  StorageState build() => super.build().copyWith(csfloatKeyRejected: true);
}

class RejectedSearch extends SearchPricesNotifier {
  @override
  SearchPrices build() => const SearchPrices(csfloatKeyRejected: true);
}

class Key extends CsfloatApiKeyNotifier {
  Key(this.initial);
  final String initial;
  @override
  String build() {
    loaded = Future.value();
    return initial;
  }

  @override
  void set(String value) => state = value;
}

/// CSFloat, which accepts only "good-key", and Steam, which always answers.
class FakeMarkets {
  final csfloatRequests = <String?>[];

  late final client = MockClient((request) async {
    if (request.url.host == 'steamcommunity.com') {
      return http.Response(jsonEncode({
        'success': true,
        'results': [{'hash_name': fever, 'sell_price': 87}],
      }), 200);
    }
    final key = request.headers['Authorization'];
    csfloatRequests.add(key);
    return key == 'good-key'
        ? http.Response(jsonEncode({'data': [{'price': 1500}]}), 200)
        : http.Response(jsonEncode({'code': 1, 'message': 'you need to be logged in to search listings'}), 403);
  });
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeMarkets markets;

  setUp(() {
    final files = Directory.systemTemp.createTempSync('csfloat_key_test');
    addTearDown(() async {
      await pumpEventQueue();
      try {
        files.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows can still be holding a file; it's in the temp folder anyway.
      }
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => files.path,
    );
    markets = FakeMarkets();
  });

  ProviderContainer start(String key) {
    final container = ProviderContainer(overrides: [
      csfloatApiKeyProvider.overrideWith(() => Key(key)),
      inventoryProvider.overrideWith(FakeInventory.new),
      storageProvider.overrideWith(FakeStorage.new),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  Future<void> run(Future<void> Function() body) => http.runWithClient(body, () => markets.client);

  test('only an answer from CSFloat itself counts as a refused key', () async {
    Future<bool> rejected(http.Response response) => http.runWithClient(() async {
          final service = CsfloatService(apiKey: 'key');
          expect(await service.fetchPrice(redline), isNull);
          return service.keyRejected;
        }, () => MockClient((_) async => response));

    expect(await rejected(http.Response('{"code":1,"message":"you need to be logged in"}', 403)), isTrue);
    expect(await rejected(http.Response('<!DOCTYPE html><title>Blocked</title>', 403)), isFalse); // Cloudflare
    expect(await rejected(http.Response('{"data":[]}', 200)), isFalse); // no listings
    expect(await rejected(http.Response('oops', 500)), isFalse);
  });

  test('the Fetch button on Home stops and shows why', () => run(() async {
        final c = start('old-key');
        await c.read(inventoryProvider.future);
        await c.read(csfloatFetchProvider.notifier).fetchPrices();
        await pumpEventQueue(times: 50);

        final fetch = c.read(csfloatFetchProvider);
        expect(fetch.error, CsfloatKeyException.message);
        expect(fetch.isFetching, isFalse);
        expect(fetch.isDone, isFalse);
        expect(markets.csfloatRequests, ['old-key']); // not one per item
      }));

  test('a storage unit says so while its Steam prices still load', () => run(() async {
        final c = start('old-key');
        await c.read(storageProvider.notifier).fetchAllPrices('42');
        final storage = c.read(storageProvider);
        expect(storage.csfloatKeyRejected, isTrue);
        expect(storage.units.single.items.single.currentPrice, 0.87);

        // The next fetch, with a working key, clears it.
        c.read(csfloatApiKeyProvider.notifier).set('good-key');
        await c.read(storageProvider.notifier).fetchCsfloatPrices('42');
        expect(c.read(storageProvider).csfloatKeyRejected, isFalse);
        expect(c.read(storageProvider).units.single.items.single.csfloatPrice, 15);
      }));

  test('without a key, a storage unit just loads its Steam prices', () => run(() async {
        final c = start('');
        await c.read(storageProvider.notifier).fetchAllPrices('42');
        expect(c.read(storageProvider).csfloatKeyRejected, isFalse);
        expect(c.read(storageProvider).units.single.items.single.currentPrice, 0.87);
        expect(markets.csfloatRequests, isEmpty);
      }));

  testWidgets('the Storage and Search tabs show the message', (tester) async {
    for (final screen in const [StorageScreen(), SearchScreen()]) {
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          storageProvider.overrideWith(RejectedStorage.new),
          searchPricesProvider.overrideWith(RejectedSearch.new),
        ],
        child: MaterialApp(home: screen),
      ));
      await tester.pump();
      expect(find.text(CsfloatKeyException.message), findsOneWidget, reason: '$screen');
    }
  });

  test('Search asks once, says so, and tries again with a new key', () => run(() async {
        final c = start('old-key');
        final search = c.read(searchPricesProvider.notifier);
        search.fetchForItems([item(fever), item(redline)]);
        await pumpEventQueue(times: 50);
        expect(c.read(searchPricesProvider).csfloatKeyRejected, isTrue);
        expect(markets.csfloatRequests, ['old-key']);

        c.read(csfloatApiKeyProvider.notifier).set('good-key');
        await pumpEventQueue();
        expect(c.read(searchPricesProvider).csfloatKeyRejected, isFalse);
        search.fetchForItems([item(fever)]);
        await pumpEventQueue(times: 50);
        expect(c.read(searchPricesProvider).csfloat[fever], 15);
      }));
}
