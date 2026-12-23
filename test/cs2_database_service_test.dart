// The Search catalog builds each skin's market name itself, because the
// source lists a skin once for all its wears. A name spelled differently from
// Steam finds no price.

import 'dart:convert';
import 'dart:io';

import 'package:de_portfolio/services/cs2_database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory files;

  setUp(() => files = useTempFiles());

  final skins = [
    {
      'name': '★ Karambit | Doppler',
      'stattrak': true,
      'souvenir': false,
      'wears': [{'name': 'Factory New'}],
    },
    {
      'name': 'AWP | Dragon Lore',
      'stattrak': false,
      'souvenir': true,
      'wears': [{'name': 'Field-Tested'}],
    },
  ];

  Future<List<String>> names() => http.runWithClient(
        () async => [
          for (final item in (await Cs2DatabaseService().loadCatalog()).items) item.marketHashName,
        ],
        () => MockClient((request) async => http.Response.bytes(
              utf8.encode(jsonEncode(request.url.path.endsWith('/skins.json') ? skins : [])),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            )),
      );

  test('spells every version the way Steam does', () async {
    expect(await names(), [
      '★ Karambit | Doppler (Factory New)',
      '★ StatTrak™ Karambit | Doppler (Factory New)',
      'AWP | Dragon Lore (Field-Tested)',
      'Souvenir AWP | Dragon Lore (Field-Tested)',
    ]);
  });

  test('downloads the catalog again if a version with wrong names saved it', () async {
    File('${files.path}/cs2_database_cache.json').writeAsStringSync(jsonEncode({
      'version': 2,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'items': [item('StatTrak™ ★ Karambit | Doppler (Factory New)').toJson()],
      'caseContents': <String, Object>{},
    }));
    expect(await names(), contains('★ StatTrak™ Karambit | Doppler (Factory New)'));
  });
}
