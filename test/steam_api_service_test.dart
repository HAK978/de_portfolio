import 'dart:convert';

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/services/steam_api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class TestSteamService extends SteamApiService {
  TestSteamService(http.Client client) : super(client: client);
  List<CS2Item>? saved;
  @override
  Future<void> saveInventoryCache(String steamId, List<CS2Item> items) async {
    saved = items;
  }
}

Map<String, dynamic> page(List<String> names) => {
  'success': 1,
  'assets': [for (final name in names) {'classid': name, 'instanceid': '0', 'amount': '1'}],
  'descriptions': [for (final name in names) {
    'classid': name, 'instanceid': '0', 'name': name, 'market_hash_name': name,
  }],
};

void main() {
  test('group IDs stay stable when Steam changes inventory order', () async {
    var names = ['AK-47 | Redline', 'Music Kit / Example'];
    final service = TestSteamService(MockClient((_) async => http.Response(jsonEncode(page(names)), 200)));
    final first = await service.fetchInventory('account');
    names = names.reversed.toList();
    final next = await service.fetchInventory('account');
    expect({for (final i in first) i.name: i.id}, {for (final i in next) i.name: i.id});
    expect(first.every((i) => !i.id.contains('/')), isTrue);
  });

  test('remembers whether Steam lets you sell an item', () async {
    final data = page(['Fever Case', '2026 Service Medal', 'Unknown']);
    final [case_ as Map, medal as Map, unknown as Map] = data['descriptions'] as List;
    data['descriptions'] = [{...case_, 'marketable': 1}, {...medal, 'marketable': 0}, unknown];
    final service = TestSteamService(MockClient((_) async => http.Response(jsonEncode(data), 200)));
    final items = await service.fetchInventory('account');
    expect({for (final i in items) i.name: i.marketable},
        {'Fever Case': true, '2026 Service Medal': false, 'Unknown': null});
  });

  test('reads the float and pattern of every copy, across pages', () async {
    Map<String, dynamic> asset(String id, String name) => {'assetid': id, 'classid': name, 'instanceid': '0', 'amount': '1'};
    // As Steam sends them: numbers as text, and a certificate we don't need.
    Map<String, dynamic> properties(String id, {String? pattern, String? float}) => {
      'assetid': id,
      'asset_properties': [
        if (pattern != null) {'propertyid': 1, 'int_value': pattern, 'name': 'Pattern Template'},
        if (float != null) {'propertyid': 2, 'float_value': float, 'name': 'Wear Rating'},
        {'propertyid': 6, 'string_value': '5545', 'name': 'Item Certificate'},
      ],
    };
    final first = page(['AK', 'Case'])
      ..['assets'] = [asset('1', 'AK'), asset('2', 'Case')]
      ..['asset_properties'] = [properties('1', pattern: '323', float: '0.263787657022476196'), properties('2')]
      ..['more_items'] = 1
      ..['last_assetid'] = '2';
    final second = page(['AK'])
      ..['assets'] = [asset('3', 'AK')]
      ..['asset_properties'] = [properties('3', pattern: '0', float: '0.1')];
    final service = TestSteamService(MockClient((request) async => http.Response(
        jsonEncode(request.url.queryParameters.containsKey('start_assetid') ? second : first), 200)));

    final items = {for (final i in await service.fetchInventory('account')) i.name: i};
    expect(items['AK']!.quantity, 2);
    expect([for (final c in items['AK']!.copies) (c.float, c.pattern)], [(0.1, 0), (0.263787657022476196, 323)]);
    expect(items['Case']!.copies, isEmpty);
  });

  test('missing item descriptions fail without caching a partial inventory', () async {
    final data = page(['a'])..['descriptions'] = [];
    final service = TestSteamService(MockClient((_) async => http.Response(jsonEncode(data), 200)));
    await expectLater(service.fetchInventory('account'), throwsFormatException);
    expect(service.saved, isNull);
  });

  test('missing pagination cursor fails instead of repeating the first page', () async {
    final data = page(['a'])..['more_items'] = 1;
    final service = TestSteamService(MockClient((_) async => http.Response(jsonEncode(data), 200)));
    await expectLater(service.fetchInventory('account'), throwsFormatException);
    expect(service.saved, isNull);
  });

  test('cancelled fetch never overwrites a complete cached inventory', () async {
    late TestSteamService service;
    service = TestSteamService(MockClient((_) async {
      service.cancelFetch();
      return http.Response(jsonEncode(page(['a'])), 200);
    }));
    await service.fetchInventory('account');
    expect(service.wasCancelled, isTrue);
    expect(service.saved, isNull);
  });

  test('successful empty inventory can be cached', () async {
    final service = TestSteamService(MockClient((_) async => http.Response('{"success":1}', 200)));
    expect(await service.fetchInventory('account'), isEmpty);
    expect(service.saved, isEmpty);
  });
}
