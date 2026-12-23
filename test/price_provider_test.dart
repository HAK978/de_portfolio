// Which items can't be sold. The Inventory tab can hide them, and fetching
// prices skips them. A regression here means we either spam Steam Market for
// items it doesn't price (service medals and coins, opened graffiti) or
// silently drop ones it does (gloves and gold stickers share the medals'
// "Extraordinary" rarity).

import 'package:flutter_test/flutter_test.dart';
import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/providers/price_provider.dart';

/// Same builder helper as cs2_item_test, duplicated to keep each test
/// file self-contained and runnable in isolation.
CS2Item makeItem({
  String id = 'asset-1',
  String name = 'AK-47 | Redline',
  String weaponType = 'Rifle',
  String skinName = 'Redline',
  String? wear = 'Field-Tested',
  String rarity = 'Classified',
  String rarityColor = '#D32CE6',
  String marketHashName = 'AK-47 | Redline (Field-Tested)',
  bool isStatTrak = false,
  double currentPrice = 0,
  bool? marketable,
  String location = 'inventory',
}) => CS2Item(
  id: id,
  name: name,
  weaponType: weaponType,
  skinName: skinName,
  wear: wear,
  rarity: rarity,
  rarityColor: rarityColor,
  isStatTrak: isStatTrak,
  currentPrice: currentPrice,
  imageUrl: 'https://example.com/img.png',
  marketHashName: marketHashName,
  marketable: marketable,
  location: location,
);

void main() {
  group('isUnsellable goes by what Steam says', () {
    test('and an item with a price can be sold, whatever Steam says', () {
      // On a trade hold Steam says "not marketable" for a week.
      final held = makeItem(name: 'Fever Case', marketHashName: 'Fever Case', wear: null, marketable: false);
      expect(held.isUnsellable, isTrue);
      expect(held.copyWith(currentPrice: 0.8).isUnsellable, isFalse);
      expect(held.copyWith(csfloatPrice: 0.7).isUnsellable, isFalse);
    });

    test('and a skin can always be sold, even if it is too new to have a price', () {
      expect(makeItem(marketable: false).isUnsellable, isFalse);
    });

    test('and a pin can be sold, although it is a collectible like the medals', () {
      final pin = makeItem(name: 'Howl Pin', weaponType: 'Collectible', marketHashName: 'Howl Pin', wear: null, marketable: true);
      expect(pin.isUnsellable, isFalse);
    });
  });

  group('isUnsellable for items saved before 1.4.0, which lack that', () {
    test('is false for an ordinary skin', () {
      expect(makeItem(rarity: 'Classified').isUnsellable, isFalse);
    });

    test('is true for opened graffiti, but not for sealed', () {
      CS2Item graffiti(String name) =>
          makeItem(name: name, weaponType: 'Graffiti', marketHashName: name, wear: null);
      expect(graffiti('Graffiti | Eco (Monarch Blue)').isUnsellable, isTrue);
      expect(graffiti('Sealed Graffiti | Eco (Monarch Blue)').isUnsellable, isFalse);
    });

    test('is false outside the inventory: storage units and Search only have sellable items', () {
      for (final location in ['storage', 'search']) {
        final pin = makeItem(name: 'Howl Pin', weaponType: 'Collectible', marketHashName: 'Howl Pin', wear: null, location: location);
        expect(pin.isUnsellable, isFalse, reason: location);
      }
    });

    test('is false for gold stickers, which share the medals\' rarity', () {
      final sticker = makeItem(
        name: 'Sticker | Crown (Gold)',
        weaponType: 'Sticker',
        rarity: 'Extraordinary',
        marketHashName: 'Sticker | Crown (Gold)',
        wear: null,
      );
      expect(sticker.isUnsellable, isFalse);
    });

    test('is true for service medals and coins', () {
      for (final name in ['5 Year Veteran Coin', 'Paris 2023 Gold Coin', '2025 Service Medal']) {
        final medal = makeItem(
          name: name,
          weaponType: 'Collectible',
          rarity: 'Extraordinary',
          marketHashName: name,
          wear: null,
        );
        expect(medal.isUnsellable, isTrue, reason: name);
      }
    });

    test('is false for gloves, which share the Extraordinary rarity', () {
      // Regression: every glove was skipped because only the rarity was
      // checked.
      final gloves = makeItem(
        name: '★ Sport Gloves | Vice',
        weaponType: 'Gloves',
        rarity: 'Extraordinary',
        marketHashName: '★ Sport Gloves | Vice (Field-Tested)',
      );
      expect(gloves.isUnsellable, isFalse);
    });

    test('is false for knives', () {
      final knife = makeItem(
        name: '★ Karambit | Doppler',
        weaponType: 'Knife',
        rarity: 'Covert',
        marketHashName: '★ StatTrak™ Karambit | Doppler (Factory New)',
      );
      expect(knife.isUnsellable, isFalse);
    });

    test('is true for the Valve-issued music kit', () {
      // Music Kit | Valve, CS:GO is the default music kit that ships
      // with every account — Steam Market refuses to list it.
      final kit = makeItem(
        name: 'Music Kit | Valve, CS:GO',
        rarity: 'High Grade',
        marketHashName: 'Music Kit | Valve, CS:GO',
        wear: null,
      );
      expect(kit.isUnsellable, isTrue);
    });

    test('is false for a different music kit (non-Valve)', () {
      // Make sure the exact-match exclusion above doesn't accidentally
      // exclude every music kit.
      final kit = makeItem(
        name: 'Music Kit | Daniel Sadowski, Crimson Assault',
        rarity: 'High Grade',
        marketHashName: 'Music Kit | Daniel Sadowski, Crimson Assault',
        wear: null,
      );
      expect(kit.isUnsellable, isFalse);
    });

  });

  group('getMarketableNames', () {
    test('dedupes identical marketHashName values', () {
      final items = [
        makeItem(id: '1', marketHashName: 'AK-47 | Redline (Field-Tested)'),
        makeItem(id: '2', marketHashName: 'AK-47 | Redline (Field-Tested)'),
        makeItem(id: '3', marketHashName: 'M4A4 | Asiimov (Minimal Wear)'),
      ];

      final names = getMarketableNames(items);

      expect(names.length, 2);
      expect(names, contains('AK-47 | Redline (Field-Tested)'));
      expect(names, contains('M4A4 | Asiimov (Minimal Wear)'));
    });

    test('filters out non-marketable items before deduping', () {
      final items = [
        makeItem(id: '1', marketHashName: 'AK-47 | Redline (Field-Tested)'),
        makeItem(
          id: '2',
          weaponType: 'Collectible',
          rarity: 'Extraordinary',
          marketHashName: '5 Year Veteran Coin',
          wear: null,
        ),
      ];

      final names = getMarketableNames(items);

      expect(names, ['AK-47 | Redline (Field-Tested)']);
    });

    test('returns empty list when all items are non-marketable', () {
      final items = [
        makeItem(
          id: '1',
          weaponType: 'Collectible',
          rarity: 'Extraordinary',
          marketHashName: '5 Year Veteran Coin',
          wear: null,
        ),
        makeItem(
          id: '2',
          marketHashName: 'Music Kit | Valve, CS:GO',
          wear: null,
        ),
      ];

      expect(getMarketableNames(items), isEmpty);
    });
  });
}
