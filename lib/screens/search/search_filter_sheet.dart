part of 'search_screen.dart';

/// Ordered sub-sections for the Rarity filter. Rarities are grouped by
/// the item category they belong to so the filter sheet isn't a flat
/// alphabetical list with random gray dots.
///
/// "Base Grade" appears under both Stickers/... and Containers, and
/// "Extraordinary" under both Stickers/... and Collectibles — these
/// are genuine overlaps in Valve's naming, and selecting the chip from
/// either section toggles the same underlying filter.
const _rarityGroups = <(String, List<String>)>[
  ('Skins', [
    'Consumer Grade',
    'Industrial Grade',
    'Mil-Spec Grade',
    'Restricted',
    'Classified',
    'Covert',
    'Contraband',
    '★',
  ]),
  ('Agents', [
    'Distinguished',
    'Exceptional',
    'Superior',
    'Master Agent',
  ]),
  ('Stickers / Patches / Keychains / Music Kits / Graffiti', [
    'Base Grade',
    'High Grade',
    'Remarkable',
    'Exotic',
    'Extraordinary',
  ]),
  ('Collectibles', ['Extraordinary']),
];

/// Subtype picker values for Containers. Individual capsules go
/// through [searchCapsuleFilterProvider] since there are hundreds.
const _containerTypes = ['Weapon Cases', 'Souvenir Packages'];

class _SearchFilterSheet extends ConsumerWidget {
  const _SearchFilterSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rarities = ref.watch(availableSearchRaritiesProvider);
    final weaponTypes = ref.watch(availableSearchWeaponTypesProvider);
    final wears = ref.watch(availableSearchWearsProvider);
    final collections = ref.watch(availableSearchCollectionsProvider);
    final capsules = ref.watch(availableCapsulesProvider);
    final rarityColors = ref.watch(rarityColorsProvider);

    final currentRarity = ref.watch(searchRarityFilterProvider);
    final currentWeapon = ref.watch(searchWeaponTypeFilterProvider);
    final currentWear = ref.watch(searchWearFilterProvider);
    final currentCollection = ref.watch(searchCollectionFilterProvider);
    final currentQuality = ref.watch(searchQualityFilterProvider);
    final currentContainerType = ref.watch(searchContainerTypeFilterProvider);
    final currentCapsules = ref.watch(searchCapsuleFilterProvider);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (context, scrollController) {
        return SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.grey[600],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Filters',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  TextButton(
                    onPressed: () => clearSearchFilters(ref),
                    child: const Text('Clear All'),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              _sectionLabel('Quality'),
              _chipWrap(
                options: const ['Normal', 'StatTrak', 'Souvenir'],
                selected: currentQuality,
                onToggle: (v) =>
                    ref.read(searchQualityFilterProvider.notifier).toggle(v),
              ),
              const SizedBox(height: 12),

              _sectionLabel('Rarity'),
              ..._buildRarityGroups(
                available: rarities.toSet(),
                selected: currentRarity,
                colors: rarityColors,
                onToggle: (v) =>
                    ref.read(searchRarityFilterProvider.notifier).toggle(v),
              ),
              const SizedBox(height: 12),

              _sectionLabel('Category'),
              _chipWrap(
                options: weaponTypes,
                selected: currentWeapon,
                onToggle: (v) => ref
                    .read(searchWeaponTypeFilterProvider.notifier)
                    .toggle(v),
              ),
              const SizedBox(height: 12),

              if (wears.isNotEmpty) ...[
                _sectionLabel('Wear'),
                _chipWrap(
                  options: wears,
                  selected: currentWear,
                  onToggle: (v) =>
                      ref.read(searchWearFilterProvider.notifier).toggle(v),
                ),
                const SizedBox(height: 12),
              ],

              _sectionLabel('Collection'),
              InkWell(
                onTap: () => _showCollectionPicker(context, collections),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    currentCollection.isEmpty
                        ? 'All Collections'
                        : '${currentCollection.length} selected',
                    style: TextStyle(
                      color: currentCollection.isEmpty
                          ? Colors.grey[500]
                          : Colors.white,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              _sectionLabel('Container Type'),
              _chipWrap(
                options: _containerTypes,
                selected: currentContainerType,
                onToggle: (v) => ref
                    .read(searchContainerTypeFilterProvider.notifier)
                    .toggle(v),
              ),
              const SizedBox(height: 8),
              InkWell(
                onTap: () => _showCapsulePicker(context, capsules),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    currentCapsules.isEmpty
                        ? 'Pick capsules (${capsules.length} available)'
                        : '${currentCapsules.length} capsule${currentCapsules.length == 1 ? '' : 's'} selected',
                    style: TextStyle(
                      color: currentCapsules.isEmpty
                          ? Colors.grey[500]
                          : Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          color: Colors.grey[400],
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _chipWrap({
    required List<String> options,
    required Set<String> selected,
    required void Function(String) onToggle,
    bool showRarityDot = false,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: options.map((opt) {
        return FilterChip(
          label: showRarityDot
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        color: CS2Colors.fromRarity(opt),
                        shape: BoxShape.circle,
                      ),
                    ),
                    Text(opt, style: const TextStyle(fontSize: 12)),
                  ],
                )
              : Text(opt, style: const TextStyle(fontSize: 12)),
          selected: selected.contains(opt),
          onSelected: (_) => onToggle(opt),
          visualDensity: VisualDensity.compact,
        );
      }).toList(),
    );
  }

  /// Build the Rarity filter body as ordered sub-sections.
  /// Skips any group whose rarities aren't present in the catalog.
  /// Anything left over lands in an "Other" bucket.
  List<Widget> _buildRarityGroups({
    required Set<String> available,
    required Set<String> selected,
    required Map<String, Color> colors,
    required void Function(String) onToggle,
  }) {
    final widgets = <Widget>[];
    final rendered = <String>{};

    for (final (title, options) in _rarityGroups) {
      final present = options.where(available.contains).toList();
      if (present.isEmpty) continue;
      widgets.add(_rarityGroupLabel(title));
      widgets.add(_rarityChipWrap(present, selected, onToggle, colors));
      widgets.add(const SizedBox(height: 8));
      rendered.addAll(present);
    }

    final leftovers = available.difference(rendered).toList()..sort();
    if (leftovers.isNotEmpty) {
      widgets.add(_rarityGroupLabel('Other'));
      widgets.add(_rarityChipWrap(leftovers, selected, onToggle, colors));
    }

    return widgets;
  }

  Widget _rarityGroupLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          color: Colors.grey[500],
          fontSize: 11,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _rarityChipWrap(
    List<String> options,
    Set<String> selected,
    void Function(String) onToggle,
    Map<String, Color> colors,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: options.map((opt) {
        final color = colors[opt] ?? const Color(0xFFB0C3D9);
        return FilterChip(
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                margin: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
              ),
              Text(opt, style: const TextStyle(fontSize: 12)),
            ],
          ),
          selected: selected.contains(opt),
          onSelected: (_) => onToggle(opt),
          visualDensity: VisualDensity.compact,
        );
      }).toList(),
    );
  }

  void _showCollectionPicker(BuildContext context, List<String> options) {
    showDialog<void>(
      context: context,
      builder: (_) => Consumer(
        builder: (_, ref, _) => ChecklistDialog(
          hint: 'Search collections...',
          options: options,
          selected: ref.watch(searchCollectionFilterProvider),
          onToggle: ref.read(searchCollectionFilterProvider.notifier).toggle,
          onClear: ref.read(searchCollectionFilterProvider.notifier).clear,
        ),
      ),
    );
  }

  void _showCapsulePicker(BuildContext context, List<String> options) {
    showDialog<void>(
      context: context,
      builder: (_) => Consumer(
        builder: (_, ref, _) => ChecklistDialog(
          hint: 'Search capsules...',
          options: options,
          selected: ref.watch(searchCapsuleFilterProvider),
          onToggle: ref.read(searchCapsuleFilterProvider.notifier).toggle,
          onClear: ref.read(searchCapsuleFilterProvider.notifier).clear,
        ),
      ),
    );
  }
}
