// Turns raw Game Coordinator (GC) items into names, pictures and types.
//
// The GC only sends numbers. For most items the item type (def_index) says
// what it is, plus the finish for weapon skins. But every sticker shares one
// item type and carries its design in an attribute, and the same goes for
// patches, graffiti, charms and music kits. (Attribute lookups based on
// CaseMove.)

const ITEM = {
  STICKER: 1209,
  MUSIC_KIT: 1314,
  SEALED_GRAFFITI: 1348,
  GRAFFITI: 1349,
  CHARM: 1355,
  PATCH: 4609,
};

const ATTRIBUTE = {
  STATTRAK: 80,
  SOUVENIR: 140,
  MUSIC_KIT: 166,
  GRAFFITI_COLOR: 233,
  CHARM: 299,
  CHARM_HIGHLIGHT: 314,
  CHARM_STICKER: 321, // the sticker sealed inside a sticker slab
};

const attribute = (raw, defIndex) => raw.attribute?.find((a) => a.def_index === defIndex);

/** An attribute's value as a whole number, or undefined. */
function attributeNumber(raw, defIndex) {
  const bytes = attribute(raw, defIndex)?.value_bytes;
  return bytes?.length >= 4 ? bytes.readUInt32LE(0) : undefined;
}

const isStatTrak = (raw) => Boolean(attribute(raw, ATTRIBUTE.STATTRAK));

/** The catalog key for an item (see SOURCES in itemCatalog.js). */
function catalogKey(raw) {
  const sticker = raw.stickers?.[0]?.sticker_id;
  switch (raw.def_index) {
    case ITEM.STICKER: return `sticker:${sticker}`;
    case ITEM.PATCH: return `patch:${sticker}`;
    case ITEM.SEALED_GRAFFITI:
    case ITEM.GRAFFITI: {
      const color = attributeNumber(raw, ATTRIBUTE.GRAFFITI_COLOR);
      return `graffiti:${sticker}${color ? `_${color}` : ''}`;
    }
    case ITEM.MUSIC_KIT:
      return `music:${attributeNumber(raw, ATTRIBUTE.MUSIC_KIT)}${isStatTrak(raw) ? '_st' : ''}`;
    case ITEM.CHARM: {
      const slab = attributeNumber(raw, ATTRIBUTE.CHARM_STICKER);
      if (slab) return `slab:${slab}`;
      const highlight = attributeNumber(raw, ATTRIBUTE.CHARM_HIGHLIGHT);
      if (highlight) return `highlight:${highlight}`;
      return `charm:${attributeNumber(raw, ATTRIBUTE.CHARM)}`;
    }
    default:
      return raw.paint_index ? `skin:${raw.def_index}/${raw.paint_index}` : `item:${raw.def_index}`;
  }
}

function wearName(paintWear) {
  // Ranges are half-open: [0, 0.07) is Factory New, [0.07, 0.15) is Minimal
  // Wear, and so on, so a float of exactly 0.07 is Minimal Wear.
  if (paintWear < 0.07) return 'Factory New';
  if (paintWear < 0.15) return 'Minimal Wear';
  if (paintWear < 0.38) return 'Field-Tested';
  if (paintWear < 0.45) return 'Well-Worn';
  return 'Battle-Scarred';
}

class ItemResolver {
  /** @param {import('./itemCatalog').ItemCatalog} catalog */
  constructor(catalog, log = console) {
    this._catalog = catalog;
    this._log = log;
  }

  get ready() {
    return this._catalog.ready;
  }

  /**
   * Converts a storage unit's items. Items missing from the catalog are kept,
   * under a placeholder name, so an item can never silently disappear.
   */
  resolveAll(rawItems) {
    const unknown = new Map();
    const items = rawItems.map((raw) => {
      if (!this._find(raw)) {
        const key = catalogKey(raw);
        unknown.set(key, (unknown.get(key) ?? 0) + 1);
      }
      return this.resolve(raw);
    });
    if (unknown.size) {
      const list = [...unknown].map(([key, count]) => `${key} ×${count}`).join(', ');
      this._log.error(`[Items] Not in the catalog: ${list}`);
    }
    return items;
  }

  resolve(raw) {
    const entry = this._find(raw);
    const { name, wear } = entry ? this._nameAndWear(raw, entry) : { name: `Unknown item (${catalogKey(raw)})`, wear: null };
    return {
      id: raw.id,
      name,
      marketHashName: wear ? `${name} (${wear})` : name,
      type: entry?.type ?? 'Other',
      wear,
      rarity: entry?.rarity ?? 'Unknown',
      rarityColor: entry?.rarityColor ?? '#b0c3d9',
      isStatTrak: isStatTrak(raw),
      isSouvenir: this._isSouvenir(raw),
      imageUrl: entry?.image ?? '',
      collection: entry?.collection ?? null,
      paintWear: raw.paint_wear || null,
      paintSeed: raw.paint_seed ?? null, // 0 is a real pattern
      defIndex: raw.def_index,
      paintIndex: raw.paint_index || null,
      tradableAfter: raw.tradable_after || null,
    };
  }

  /** The name an item sells under, or null if it isn't in the catalog. */
  marketHashName(raw) {
    return this._find(raw) ? this.resolve(raw).marketHashName : null;
  }

  _find(raw) {
    const key = catalogKey(raw);
    // Some graffiti come in one fixed color, so they're listed without one.
    return this._catalog.get(key) ?? this._catalog.get(key.replace(/^(graffiti:\d+)_\d+$/, '$1'));
  }

  // Souvenir packages carry the same attribute, but only skins get the prefix.
  _isSouvenir(raw) {
    return Boolean(raw.paint_index && attribute(raw, ATTRIBUTE.SOUVENIR));
  }

  _nameAndWear(raw, entry) {
    let { name } = entry;
    // Steam's market names put the star first: "★ StatTrak™ Karambit | Doppler".
    if (isStatTrak(raw) && !name.includes('StatTrak™')) {
      name = name.startsWith('★ ') ? `★ StatTrak™ ${name.slice(2)}` : `StatTrak™ ${name}`;
    }
    if (this._isSouvenir(raw)) name = `Souvenir ${name}`;
    // The catalog only lists sealed graffiti.
    if (raw.def_index === ITEM.GRAFFITI) name = name.replace('Sealed ', '');

    const wear = raw.paint_index && raw.paint_wear !== undefined ? wearName(raw.paint_wear) : null;
    return { name, wear };
  }
}

module.exports = { ItemResolver, catalogKey };
