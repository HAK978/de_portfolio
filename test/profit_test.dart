// Working out what was paid for the copies you still have, and the profit.

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/models/purchase.dart';
import 'package:de_portfolio/services/profit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Purchase bought(double price, int day, {String name = fever, int quantity = 1, double? float, String? id}) => Purchase(
      id: id ?? '$name-$day-$price',
      source: float == null ? PurchaseSource.steam : PurchaseSource.csfloat,
      name: name,
      price: price,
      at: DateTime(2026, 1, day),
      quantity: quantity,
      float: float,
    );

void main() {
  group('what was paid', () {
    test('is unknown without a purchase or a typed-in price', () {
      expect(paidFor(item(fever, quantity: 3)), isNull);
    });

    test('a typed-in price counts for every copy, whatever was bought', () {
      final paid = paidFor(item(fever, quantity: 3), typedIn: 2, purchases: [bought(9, 1)])!;
      expect((paid.each, paid.copies, paid.typedIn), (2, 3, true));
      expect(paidFor(item(fever), typedIn: 0)!.each, 0); // it was free
    });

    test('takes the newest purchases, as older ones were probably sold first', () {
      final paid = paidFor(item(fever, quantity: 3), purchases: [
        bought(1, 1, quantity: 5),
        bought(4, 9),
        bought(2, 5),
      ])!;
      expect(paid.copies, 3);
      expect(paid.each, closeTo((4 + 2 + 1) / 3, 1e-9));
      expect(paid.purchases.map((p) => p.price), [4, 2, 1]);
    });

    test('only covers as many copies as were bought', () {
      final paid = paidFor(item(fever, quantity: 14), purchases: [bought(1, 1), bought(2, 2, quantity: 2)])!;
      expect(paid.copies, 3);
      expect(paid.each, closeTo(5 / 3, 1e-9));
    });

    test('gives a copy with the same float its own purchase, even an old one', () {
      final skin = item(redline, quantity: 2).copyWith(copies: const [ItemCopy(0.2), ItemCopy(0.31)]);
      final paid = paidFor(skin, purchases: [
        bought(50, 9, name: redline, float: 0.25), // sold since
        bought(20, 1, name: redline, float: 0.31000000012),
      ])!;
      expect((paid.each, paid.copies), (20, 1));
    });

    test('uses purchases without a float for the other copies', () {
      final skin = item(redline, quantity: 2).copyWith(copies: const [ItemCopy(0.2), ItemCopy(0.31)]);
      final paid = paidFor(skin, purchases: [
        bought(20, 1, name: redline, float: 0.31),
        bought(30, 2, name: redline),
        bought(40, 3, name: redline),
      ])!;
      expect((paid.each, paid.copies), (30, 2)); // the 20 and the newest, 40
    });

    test('doesn\'t rule a purchase out while the floats of some copies are unknown', () {
      final skin = item(redline, quantity: 2).copyWith(copies: const [ItemCopy(0.2)]);
      final paid = paidFor(skin, purchases: [bought(50, 9, name: redline, float: 0.25)])!;
      expect((paid.each, paid.copies), (50, 1));
    });

    test('counts two purchases of the same float only once', () {
      final skin = item(redline).copyWith(copies: const [ItemCopy(0.2)]);
      final paid = paidFor(skin, purchases: [
        bought(10, 1, name: redline, float: 0.2),
        bought(15, 9, name: redline, float: 0.2), // sold and bought back
      ])!;
      expect(paid.copies, 1);
      expect(paid.each, 15);
    });
  });

  group('the profit', () {
    test('is on the copies with a known price', () {
      final cases = item(fever, price: 3, quantity: 14);
      final profit = Profit.on(cases, paidFor(cases, purchases: [bought(2, 1, quantity: 4)])!)!;
      expect((profit.paid, profit.worth, profit.dollars, profit.percent, profit.copies), (8, 12, 4, 50, 4));
    });

    test('has no percentage for something that was free', () {
      final gift = item(fever, price: 3);
      final profit = Profit.on(gift, paidFor(gift, typedIn: 0)!)!;
      expect((profit.dollars, profit.percent), (3, null));
    });

    test('is unknown while an item has no price', () {
      final skin = item(redline);
      expect(Profit.on(skin, paidFor(skin, typedIn: 5)!), isNull);
    });

    test('adds up', () {
      const a = Profit(paid: 10, worth: 15, copies: 1), b = Profit(paid: 30, worth: 20, copies: 2);
      final both = a + b;
      expect((both.paid, both.worth, both.dollars, both.percent, both.copies), (40, 35, -5, -12.5, 3));
    });
  });
}
