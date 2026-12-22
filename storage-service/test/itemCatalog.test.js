// Tests for the item catalog (itemCatalog.js): where every storage item's
// name, picture and type comes from. No network; see fixtures/catalog.js.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { ItemCatalog } = require('../itemCatalog');
const { fakeGitHub, smallCatalog, quiet } = require('./fixtures/catalog');

const tempFile = (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'catalog-'));
  t.after(() => fs.rmSync(dir, { recursive: true }));
  return path.join(dir, 'catalog.json');
};

test('uses the same type and rarity names as the Steam inventory', async () => {
  const catalog = smallCatalog();
  await catalog.refresh();
  const typeOf = (key) => catalog.get(key).type;
  assert.equal(typeOf('skin:7/282'), 'Rifle');
  assert.equal(typeOf('skin:9/279'), 'Sniper Rifle');
  assert.equal(typeOf('skin:35/537'), 'Shotgun');
  assert.equal(typeOf('skin:14/902'), 'Machinegun');
  assert.equal(typeOf('skin:507/418'), 'Knife');
  assert.equal(typeOf('item:7007'), 'Container');
  assert.equal(typeOf('charm:1'), 'Charm');
  assert.equal(catalog.get('sticker:13').rarity, 'High Grade');
});

test('is only ready once most items would have a name', async () => {
  const github = fakeGitHub();
  const { stickers } = github.files;
  delete github.files.stickers;
  const catalog = smallCatalog(github);
  assert.deepEqual(await catalog.refresh(), ['stickers']);
  assert.equal(catalog.ready, false);

  github.files.stickers = stickers;
  assert.deepEqual(await catalog.refresh(), []);
  assert.equal(catalog.ready, true);
});

test('one missing file does not hold back the others', async () => {
  const github = fakeGitHub();
  delete github.files.highlights;
  const catalog = smallCatalog(github);
  assert.deepEqual(await catalog.refresh(), ['highlights']);
  assert.equal(catalog.ready, true);
  assert.equal(catalog.get('item:7007').name, 'Fever Case');
});

test('keeps the previous version of a file that looks broken', async () => {
  const github = fakeGitHub();
  const catalog = smallCatalog(github);
  await catalog.refresh();

  github.files.crates = [];
  assert.deepEqual(await catalog.refresh(), ['crates']);
  assert.equal(catalog.get('item:7007').name, 'Fever Case');
});

test('rejects files far smaller than the real ones', async () => {
  const catalog = new ItemCatalog({ fetch: fakeGitHub().fetch, log: quiet });
  await catalog.refresh();
  assert.equal(catalog.ready, false);
});

test('picks up new items, and skips files that have not changed', async () => {
  const github = fakeGitHub();
  const catalog = smallCatalog(github);
  await catalog.refresh();
  github.requests.length = 0;

  github.files.crates.push({ id: 'crate-9999', name: 'Brand New Case', def_index: '9999' });
  await catalog.refresh();
  assert.equal(catalog.get('item:9999').name, 'Brand New Case');
  assert.deepEqual(github.requests.filter((r) => !r.unchanged).map((r) => r.file), ['crates']);
});

test('starts from the copy on disk when GitHub is unreachable', async (t) => {
  const cacheFile = tempFile(t);
  await smallCatalog(fakeGitHub(), { cacheFile }).refresh();

  const offline = smallCatalog({ fetch: async () => { throw new Error('offline'); } }, { cacheFile });
  offline.start();
  assert.equal(offline.ready, true);
  assert.equal(offline.get('skin:7/282').name, 'AK-47 | Redline');
});

test('ignores a damaged copy on disk', async (t) => {
  const cacheFile = tempFile(t);
  fs.writeFileSync(cacheFile, '{"format":1,"files":{');
  const catalog = smallCatalog(fakeGitHub(), { cacheFile });
  catalog.start();
  assert.equal(catalog.ready, false);
});

test('only passes on https pictures', async () => {
  const github = fakeGitHub();
  github.files.crates[0].image = 'javascript:alert(1)';
  const catalog = smallCatalog(github);
  await catalog.refresh();
  assert.equal(catalog.get(`item:${github.files.crates[0].def_index}`).image, '');
  assert.match(catalog.get('item:7007').image, /^https:\/\//);
});
