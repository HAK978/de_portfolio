// Names, pictures, rarities and types for every CS2 item.
//
// Source: ByMykel/CSGO-API, the catalog the app's Search tab also uses. It's
// generated from the game's own files after every CS2 update. (The list used
// before this one stopped updating in May 2024, so newer items were silently
// missing.)
//
// A trimmed copy is kept on disk, so a restart works even if GitHub is
// unreachable, and files that haven't changed aren't downloaded again.

const fs = require('fs');

const BASE_URL = 'https://raw.githubusercontent.com/ByMykel/CSGO-API/main/public/api/en';
const DOWNLOAD_TIMEOUT_MS = 60 * 1000;
const REFRESH_MS = 24 * 60 * 60 * 1000;
const RETRY_MS = 5 * 60 * 1000;

// Bump when SOURCES or extract() change, so copies on disk are rebuilt.
const FORMAT = 1;

const SNIPER_RIFLES = ['AWP', 'SSG 08', 'SCAR-20', 'G3SG1'];
const SHOTGUNS = ['Nova', 'XM1014', 'MAG-7', 'Sawed-Off'];

/** Steam's own name for a weapon's type, so it matches the main inventory. */
function weaponType({ weapon, category }) {
  switch (category.name) {
    case 'Pistols': return 'Pistol';
    case 'SMGs': return 'SMG';
    case 'Rifles': return SNIPER_RIFLES.includes(weapon.name) ? 'Sniper Rifle' : 'Rifle';
    case 'Heavy': return SHOTGUNS.includes(weapon.name) ? 'Shotgun' : 'Machinegun';
    case 'Knives': return 'Knife';
    default: return category.name; // Gloves, Equipment
  }
}

/**
 * The catalog's files and how to look their entries up. Keys follow how the
 * Game Coordinator identifies an item (see itemResolver.js).
 *
 * A file with fewer than `min` entries (about half of today's count) is
 * treated as broken. Without the `core` files most items would have no name,
 * so storage contents aren't served until those are loaded.
 */
const SOURCES = [
  {
    file: 'skins', core: true, min: 1100, type: weaponType,
    // Knives without a finish have no paint_index.
    key: (x) => (Number(x.paint_index) ? `skin:${x.weapon.weapon_id}/${x.paint_index}` : `item:${x.weapon.weapon_id}`),
  },
  { file: 'stickers', core: true, min: 6000, type: 'Sticker', key: (x) => `sticker:${x.def_index}` },
  // "Souvenir Highlight" packages share their item type with the regular ones.
  { file: 'crates', core: true, min: 240, type: 'Container', key: (x) => (x.type === 'Souvenir Highlight' ? null : `item:${x.def_index}`) },
  { file: 'sticker_slabs', min: 6000, type: 'Charm', key: (x) => `slab:${x.def_index}` },
  { file: 'keychains', min: 40, type: 'Charm', key: (x) => `charm:${x.def_index}` },
  { file: 'highlights', min: 450, type: 'Charm', key: (x) => `highlight:${x.def_index}` },
  { file: 'patches', min: 55, type: 'Patch', key: (x) => `patch:${x.def_index}` },
  // IDs look like "graffiti-1697_12", where 12 is the color.
  { file: 'graffiti', min: 1000, type: 'Graffiti', key: (x) => `graffiti:${x.id.replace('graffiti-', '')}` },
  {
    file: 'music_kits', min: 100, type: 'Music Kit',
    key: (x) => `music:${x.id.replace('music_kit-', '')}`, // "3", or "3_st" for StatTrak
    name: (x) => x.market_hash_name ?? `Music Kit | ${x.name}`,
  },
  { file: 'agents', min: 30, type: 'Agent', key: (x) => `item:${x.def_index}` },
  { file: 'keys', min: 20, type: 'Key', key: (x) => `item:${x.def_index}` },
  { file: 'collectibles', min: 340, type: 'Collectible', key: (x) => `item:${x.def_index}` },
  { file: 'tools', min: 4, type: 'Tool', key: (x) => `item:${x.def_index}` },
];

/** Keeps only what the service needs from one downloaded file. */
function extract(source, list) {
  const entries = {};
  for (const x of list) {
    const key = source.key(x);
    const name = source.name ? source.name(x) : x.market_hash_name ?? x.name;
    if (!key || !name) continue;
    entries[key] = {
      name,
      type: typeof source.type === 'function' ? source.type(x) : source.type,
      rarity: x.rarity?.name ?? 'Base Grade',
      rarityColor: x.rarity?.color ?? '#b0c3d9',
      image: x.image?.startsWith('https://') ? x.image : '',
      collection: x.collections?.[0]?.name ?? null,
    };
  }
  return entries;
}

class ItemCatalog {
  /**
   * @param {object} options
   * @param {string} [options.cacheFile] Where to keep the copy on disk.
   * @param {object[]} [options.sources]
   * @param {typeof fetch} [options.fetch]
   * @param {Pick<Console, 'log' | 'error'>} [options.log]
   */
  constructor({ cacheFile = null, sources = SOURCES, fetch = globalThis.fetch, log = console } = {}) {
    this._cacheFile = cacheFile;
    this._sources = sources;
    this._fetch = fetch;
    this._log = log;
    this._files = {}; // file name → { etag, entries }
    this._index = new Map();
  }

  /** Whether there's enough data to name most items. */
  get ready() {
    return this._sources.every((s) => !s.core || this._files[s.file]);
  }

  get size() {
    return this._index.size;
  }

  /** The entry for a key like "sticker:123", or null. */
  get(key) {
    return this._index.get(key) ?? null;
  }

  /** Loads the copy on disk, then keeps the catalog current in the background. */
  start() {
    this._loadFromDisk();
    this._refreshAndReschedule();
  }

  async _refreshAndReschedule() {
    const failed = await this.refresh();
    setTimeout(() => this._refreshAndReschedule(), failed.length ? RETRY_MS : REFRESH_MS).unref();
  }

  /**
   * Downloads the files that changed. A file that can't be downloaded or
   * looks broken keeps its previous version. Returns those files' names.
   */
  async refresh() {
    const updated = [];
    const failed = [];
    // One at a time: the largest is 19 MB and the VM has 1 GB of memory.
    for (const source of this._sources) {
      try {
        if (await this._refreshFile(source)) updated.push(source.file);
      } catch (err) {
        failed.push(source.file);
        this._log.error(`[Items] Could not update ${source.file}: ${err.message}`);
      }
    }
    if (updated.length) {
      this._rebuildIndex();
      this._saveToDisk();
      this._log.log(`[Items] Updated ${updated.join(', ')} (${this.size} items)`);
    }
    return failed;
  }

  async _refreshFile(source) {
    const etag = this._files[source.file]?.etag;
    const res = await this._fetch(`${BASE_URL}/${source.file}.json`, {
      headers: etag ? { 'If-None-Match': etag } : {},
      signal: AbortSignal.timeout(DOWNLOAD_TIMEOUT_MS),
    });
    if (res.status === 304) return false;
    if (!res.ok) throw new Error(`HTTP ${res.status}`);

    const entries = extract(source, await res.json());
    const count = Object.keys(entries).length;
    if (count < source.min) throw new Error(`only ${count} items, looks broken`);
    this._files[source.file] = { etag: res.headers.get('etag'), entries };
    return true;
  }

  _rebuildIndex() {
    this._index = new Map(Object.values(this._files).flatMap((f) => Object.entries(f.entries)));
  }

  _loadFromDisk() {
    if (!this._cacheFile) return;
    try {
      const saved = JSON.parse(fs.readFileSync(this._cacheFile, 'utf8'));
      if (saved.format !== FORMAT) return;
      this._files = saved.files;
      this._rebuildIndex();
      this._log.log(`[Items] Loaded ${this.size} items from disk`);
    } catch (err) {
      if (err.code !== 'ENOENT') this._log.error('[Items] Could not read the saved catalog:', err.message);
    }
  }

  _saveToDisk() {
    if (!this._cacheFile) return;
    try {
      // Write, then rename, so a crash can't leave a half-written file.
      const tmp = `${this._cacheFile}.tmp`;
      fs.writeFileSync(tmp, JSON.stringify({ format: FORMAT, files: this._files }));
      fs.renameSync(tmp, this._cacheFile);
    } catch (err) {
      this._log.error('[Items] Could not save the catalog:', err.message);
    }
  }
}

module.exports = { ItemCatalog, SOURCES };
