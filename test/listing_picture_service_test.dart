// Finding Steam's large pictures of skins: which copy's picture to use, and
// asking Steam as little as possible.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/services/listing_picture_service.dart';
import 'package:de_portfolio/services/steam_market_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

const _pictures = 'https://shared.fastly.steamstatic.com/market_listings/ea/730';

/// A copy for sale, as Steam's item page gets it.
Map<String, Object?> listing(String id, {double? float, int stickers = 0, String? picture, bool pictured = true}) => {
      'listingid': id,
      'enhanced_appearances': [
        if (pictured) ...[
          {'mime_type': 'image/avif', 'url': picture ?? '$_pictures/$id/0.avif'},
          {'mime_type': 'image/avif', 'url': '$_pictures/$id/1.avif'},
        ],
      ],
      'asset': {
        'asset_properties': [
          {'propertyid': 1, 'int_value': '410'},
          if (float != null) {'propertyid': 2, 'float_value': float},
        ],
        'asset_accessories': [for (var i = 0; i < stickers; i++) {'classid': '$i'}],
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final skin = item(redline).copyWith(copies: const [ItemCopy(0.2)]);
  late FakeItemPages pages;
  late Directory files;
  late bool unreadable;

  setUp(() {
    files = useTempFiles();
    pages = FakeItemPages();
    unreadable = false;
  });

  /// "Converts" a picture into its address, to tell them apart.
  ListingPictureService service() => ListingPictureService(
        market: pages,
        convert: (picture) async =>
            unreadable ? throw const FormatException('unreadable') : Uint8List.fromList(utf8.encode('$picture')),
      );
  Future<String?> find([CS2Item? item]) async => (await service().find(item ?? skin))?.readAsStringSync();
  void forSale(List<Map<String, Object?>> listings) =>
      pages.answers['QueryListingsForItem'] = {'eResult': 1, 'listings': listings};

  test('asks for the exact item and takes the picture from the inventory\'s angle', () async {
    forSale([listing('1', float: 0.3)]);
    expect(await find(), '$_pictures/1/0.avif');
    final (question, about) = pages.asked.single;
    expect(question, 'QueryListingsForItem');
    expect(about.single, containsPair('strItemName', redline));
    expect(about.single, containsPair('disableGrouping', true));
  });

  test('prefers a copy without stickers, then the closest float', () async {
    forSale([
      listing('stickered', float: 0.2, stickers: 4),
      listing('worn', float: 0.37),
      listing('closest', float: 0.22),
      listing('fresher', float: 0.16),
      listing('no picture', float: 0.2, pictured: false),
    ]);
    expect(await find(), '$_pictures/closest/0.avif');
  });

  test('works without knowing the item\'s own float', () async {
    forSale([listing('stickered', float: 0.2, stickers: 1), listing('plain', float: 0.3)]);
    expect(await find(skin.copyWith(copies: [])), '$_pictures/plain/0.avif');
  });

  test('only takes pictures from Steam', () async {
    forSale([
      listing('1', picture: 'https://example.com/a.avif'),
      listing('2', picture: 'http://shared.fastly.steamstatic.com/a.avif'),
      listing('3', picture: 'https://notsteamstatic.com/a.avif'),
    ]);
    expect(await find(), isNull);
  });

  test('doesn\'t ask about things that have none, such as cases', () async {
    expect(await find(item(fever, type: 'Container')), isNull);
    expect(pages.asked, isEmpty);
  });

  test('keeps the picture, also for after a restart', () async {
    forSale([listing('1')]);
    await find();
    forSale([listing('2')]);
    expect(await find(), '$_pictures/1/0.avif');
    expect(pages.asked, hasLength(1));
    // Another wear is another picture.
    expect(await find(item('AK-47 | Redline (Minimal Wear)')), '$_pictures/2/0.avif');
  });

  test('looks again the next day if none was for sale', () async {
    forSale([]);
    expect(await find(), isNull);
    expect(await find(), isNull);
    expect(pages.asked, hasLength(1));

    final note = Directory('${files.path}/large_pictures').listSync().single as File;
    note.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 25)));
    forSale([listing('1')]);
    expect(await find(), isNotNull);
  });

  test('keeps nothing if a picture can\'t be read', () async {
    forSale([listing('1')]);
    unreadable = true;
    await expectLater(service().find(skin), throwsFormatException);
    unreadable = false;
    expect(await find(), '$_pictures/1/0.avif');
  });

  test('says so when Steam is limiting, and remembers nothing', () async {
    await expectLater(service().find(skin), throwsA(isA<SteamBusyException>()));
    forSale([listing('1')]);
    expect(await find(), isNotNull);
  });

  test('doesn\'t take a busy or unclear answer for "none for sale"', () async {
    for (final answer in <Object?>[{'eResult': 10, 'listings': <Object?>[]}, <String, Object?>{}, 'text', null]) {
      pages.answers['QueryListingsForItem'] = answer;
      await expectLater(service().find(skin), throwsA(isA<SteamBusyException>()), reason: '$answer');
    }
    forSale([listing('1')]);
    expect(await find(), isNotNull); // right away, not the next day
  });

  test('skips listings it can\'t read', () async {
    pages.answers['QueryListingsForItem'] = {
      'eResult': 1,
      'listings': [<String, Object?>{}, {'asset': 1}, null, listing('good')],
    };
    expect(await find(), '$_pictures/good/0.avif');
  });
}
