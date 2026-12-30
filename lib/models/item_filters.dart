// Item types and rarities for the filters, spelled exactly as Steam spells
// them ("Machinegun", "Mil-Spec Grade"). Filters compare these with each
// item, so any other spelling matches nothing.

/// Every item type, in the order the filters show them.
const steamItemTypes = [
  'Rifle',
  'Sniper Rifle',
  'Pistol',
  'SMG',
  'Shotgun',
  'Machinegun',
  'Equipment',
  'Knife',
  'Gloves',
  'Container',
  'Sticker',
  'Charm',
  'Agent',
  'Patch',
  'Graffiti',
  'Music Kit',
  'Key',
  'Pass',
  'Tool',
  'Collectible',
];

/// Every rarity, in the order the filters show them.
const steamRarities = [
  // Skins
  'Extraordinary',
  'Contraband',
  'Covert',
  'Classified',
  'Restricted',
  'Mil-Spec Grade',
  'Industrial Grade',
  'Consumer Grade',
  // Agents
  'Master',
  'Superior',
  'Exceptional',
  'Distinguished',
  // Stickers, charms, cases and the rest
  'Exotic',
  'Remarkable',
  'High Grade',
  'Base Grade',
];

/// Every wear, best first.
const steamWears = [
  'Factory New',
  'Minimal Wear',
  'Field-Tested',
  'Well-Worn',
  'Battle-Scarred',
];

/// The [names] to offer as filters: those your items have, so that every one
/// matches something, plus any already [selected], so it can be turned off.
List<String> filterOptions(
  List<String> names,
  Iterable<String> yourItems,
  Set<String> selected,
) {
  final shown = {...yourItems, ...selected};
  return names.where(shown.contains).toList();
}
