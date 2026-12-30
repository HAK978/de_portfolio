// Tests for turning raw Game Coordinator items into market names
// (itemResolver.js). The market name is the key every price lookup uses, so
// a wrong name means an item silently shows no price.

const { test, before } = require('node:test');
const assert = require('node:assert/strict');
const { ItemResolver } = require('../itemResolver');
const { smallCatalog, quiet } = require('./fixtures/catalog');

const attribute = (defIndex, value = 0) => {
  const bytes = Buffer.alloc(4);
  bytes.writeUInt32LE(value);
  return { def_index: defIndex, value_bytes: bytes };
};
const STATTRAK = attribute(80);
const SOUVENIR = attribute(140);

const redline = (wear, extra = {}) =>
  ({ id: '1', def_index: 7, paint_index: 282, paint_wear: wear, quality: 4, rarity: 5, ...extra });
const withSticker = (defIndex, stickerId, extra = {}) =>
  ({ id: '1', def_index: defIndex, stickers: [{ slot: 0, sticker_id: stickerId }], ...extra });

let resolver;
before(async () => {
  const catalog = smallCatalog();
  await catalog.refresh();
  resolver = new ItemResolver(catalog, quiet);
});
const nameOf = (raw) => resolver.resolve(raw).marketHashName;

test('names a skin with its wear, and passes on what the app shows', () => {
  const item = resolver.resolve(redline(0.2));
  assert.equal(item.name, 'AK-47 | Redline');
  assert.equal(item.marketHashName, 'AK-47 | Redline (Field-Tested)');
  assert.equal(item.type, 'Rifle');
  assert.equal(item.rarity, 'Classified');
  assert.equal(item.collection, 'The Phoenix Collection');
  assert.equal(item.isStatTrak, false);
  assert.match(item.imageUrl, /^https:\/\/community\.akamai\.steamstatic\.com\/economy\/image\//);
});

test('uses the exact rarity Steam shows', () => {
  assert.equal(resolver.resolve({ id: '4', def_index: 16, paint_index: 309, paint_wear: 0.3 }).rarity, 'Contraband');
  assert.equal(resolver.resolve({ id: '5', def_index: 7007 }).rarity, 'Base Grade');
});

test('StatTrak knives put the star first, like Steam does', () => {
  const knife = { id: '2', def_index: 507, paint_index: 418, paint_wear: 0.01, attribute: [STATTRAK] };
  assert.equal(nameOf(knife), '★ StatTrak™ Karambit | Doppler (Factory New)');
});

test('knives without a finish have no wear', () => {
  assert.equal(nameOf({ id: '2', def_index: 507 }), '★ Karambit');
  assert.equal(nameOf({ id: '2', def_index: 507, attribute: [STATTRAK] }), '★ StatTrak™ Karambit');
});

test('Souvenir skins get the prefix, souvenir packages do not', () => {
  assert.equal(nameOf(redline(0.2, { attribute: [SOUVENIR] })), 'Souvenir AK-47 | Redline (Field-Tested)');
  const souvenirPackage = resolver.resolve({ id: '3', def_index: 5120, attribute: [SOUVENIR] });
  assert.equal(souvenirPackage.marketHashName, 'Austin 2025 Inferno Souvenir Package');
  assert.equal(souvenirPackage.isSouvenir, false);
});

test('wear ranges are half-open at every boundary', () => {
  const wearOf = (f) => resolver.resolve(redline(f)).wear;
  assert.equal(wearOf(0), 'Factory New');
  assert.equal(wearOf(0.0699), 'Factory New');
  assert.equal(wearOf(0.07), 'Minimal Wear');
  assert.equal(wearOf(0.15), 'Field-Tested');
  assert.equal(wearOf(0.38), 'Well-Worn');
  assert.equal(wearOf(0.45), 'Battle-Scarred');
  assert.equal(wearOf(1), 'Battle-Scarred');
});

test('names items the old list was missing', () => {
  assert.equal(nameOf({ id: '5', def_index: 7007 }), 'Fever Case');
  assert.equal(nameOf({ id: '5', def_index: 5176 }), 'Sealed Genesis Terminal');
});

test('reads the design of stickers, patches and graffiti', () => {
  assert.equal(nameOf(withSticker(1209, 13)), 'Sticker | Lucky 13');
  assert.equal(nameOf(withSticker(4609, 4550)), 'Patch | Crazy Banana');
  assert.equal(nameOf(withSticker(1348, 1697, { attribute: [attribute(233, 1)] })), 'Sealed Graffiti | X-Axes (Brick Red)');
  assert.equal(nameOf(withSticker(1349, 1697, { attribute: [attribute(233, 1)] })), 'Graffiti | X-Axes (Brick Red)');
  assert.equal(nameOf(withSticker(1348, 1653)), 'Sealed Graffiti | Blood Boiler');
  assert.equal(nameOf(withSticker(1348, 1653, { attribute: [attribute(233, 4)] })), 'Sealed Graffiti | Blood Boiler');
});

test('reads charms, highlight charms and sticker slabs', () => {
  const charm = (...attributes) => ({ id: '6', def_index: 1355, attribute: attributes });
  assert.equal(nameOf(charm(attribute(299, 1))), "Charm | Lil' Ava");
  assert.equal(nameOf(charm(attribute(299, 37), attribute(321, 13))), 'Sticker Slab | Lucky 13');
  assert.equal(
    nameOf(charm(attribute(299, 36), attribute(314, 1))),
    'Souvenir Charm | Austin 2025 Highlight | chopper Double Kill',
  );
});

test('reads music kits, including StatTrak ones', () => {
  const kit = (id, ...more) => ({ id: '8', def_index: 1314, attribute: [attribute(166, id), ...more] });
  assert.equal(nameOf(kit(3)), 'Music Kit | Daniel Sadowski, Crimson Assault');
  assert.equal(nameOf(kit(3, STATTRAK)), 'StatTrak™ Music Kit | Daniel Sadowski, Crimson Assault');
  assert.equal(nameOf(kit(2)), 'Music Kit | Valve, CS:GO');
});

test('agents keep their own name when they wear patches', () => {
  assert.equal(nameOf(withSticker(4613, 4550)), 'Bloody Darryl The Strapped | The Professionals');
});

test('keeps items it does not know, so none go missing', () => {
  const items = resolver.resolveAll([
    redline(0.2),
    { id: '6', def_index: 999999 },
    withSticker(1209, 999999),
    { id: '7', def_index: 507, paint_index: 999999, paint_wear: 0.1 }, // a finish newer than the catalog
  ]);
  assert.deepEqual(items.map((i) => i.marketHashName), [
    'AK-47 | Redline (Field-Tested)',
    'Unknown item (item:999999)',
    'Unknown item (sticker:999999)',
    'Unknown item (skin:507/999999)',
  ]);
  assert.equal(items[1].type, 'Other');
});

test('marketHashName is null for unknown items, so their floats are skipped', () => {
  assert.equal(resolver.marketHashName(redline(0.2)), 'AK-47 | Redline (Field-Tested)');
  assert.equal(resolver.marketHashName({ id: '6', def_index: 999999, paint_wear: 0.5 }), null);
});

test('passes on the pattern number, including 0', () => {
  const skin = { id: '1', def_index: 7, paint_index: 282, paint_wear: 0.2 };
  assert.equal(resolver.resolve({ ...skin, paint_seed: 323 }).paintSeed, 323);
  assert.equal(resolver.resolve({ ...skin, paint_seed: 0 }).paintSeed, 0);
  assert.equal(resolver.resolve(skin).paintSeed, null);
});
