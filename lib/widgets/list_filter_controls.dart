import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/cs2_collections.dart';
import '../models/cs2_item.dart';
import '../models/item_filters.dart';
import '../providers/list_filters.dart';
import '../theme/app_theme.dart';

// The search box, sort menu and filter sheet that Inventory and Storage share.
// Each takes the provider of the list it controls.

/// The search box above a list.
class ListSearchField extends ConsumerStatefulWidget {
  const ListSearchField({super.key, required this.filters, required this.hint});

  final ListFiltersProvider filters;
  final String hint;

  @override
  ConsumerState<ListSearchField> createState() => _ListSearchFieldState();
}

class _ListSearchFieldState extends ConsumerState<ListSearchField> {
  late final _text = TextEditingController(text: ref.read(widget.filters).query);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasText = ref.watch(widget.filters.select((f) => f.query.isNotEmpty));
    final search = ref.read(widget.filters.notifier).search;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: TextField(
        controller: _text,
        onChanged: search,
        decoration: InputDecoration(
          hintText: widget.hint,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: hasText
              ? IconButton(
                  icon: const Icon(Icons.clear, size: 20),
                  onPressed: () {
                    _text.clear();
                    search('');
                  },
                )
              : null,
          filled: true,
          fillColor: Theme.of(context).colorScheme.surface,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}

/// Opens the filter sheet. Has a dot while a filter is on.
class ListFilterButton extends ConsumerWidget {
  const ListFilterButton({super.key, required this.filters, required this.sheet});

  final ListFiltersProvider filters;
  final WidgetBuilder sheet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return IconButton(
      icon: Badge(
        isLabelVisible: ref.watch(filters.select((f) => f.isActive)),
        smallSize: 8,
        child: const Icon(Icons.filter_list),
      ),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        backgroundColor: Theme.of(context).colorScheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: sheet,
      ),
    );
  }
}

class ListSortButton extends ConsumerWidget {
  const ListSortButton({super.key, required this.filters});

  final ListFiltersProvider filters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(filters.select((f) => f.sort));
    return PopupMenuButton<SortOption>(
      icon: const Icon(Icons.sort),
      onSelected: ref.read(filters.notifier).sortBy,
      itemBuilder: (_) => [
        for (final option in SortOption.values)
          PopupMenuItem(
            value: option,
            child: Row(
              children: [
                SizedBox(width: 26, child: option == current ? const Icon(Icons.check, size: 18) : null),
                Text(option.label),
              ],
            ),
          ),
      ],
    );
  }
}

class ListFilterSheet extends ConsumerWidget {
  const ListFilterSheet({super.key, required this.filters, required this.items, this.top});

  final ListFiltersProvider filters;

  /// All items of the list, which decide what there is to filter by.
  final Iterable<CS2Item> items;

  /// Shown above the filters.
  final Widget? top;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chosen = ref.watch(filters);
    final notifier = ref.read(filters.notifier);

    Widget chips(
      String title,
      List<String> options,
      Set<String> selected,
      ValueChanged<String> onToggle, {
      Color Function(String)? dotColor,
    }) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Title(title),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final option in options)
                  FilterChip(
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (dotColor != null)
                          Container(
                            width: 10,
                            height: 10,
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(color: dotColor(option), shape: BoxShape.circle),
                          ),
                        Text(option, style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                    selected: selected.contains(option),
                    onSelected: (_) => onToggle(option),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
        );

    return SingleChildScrollView(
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
              const Text('Filters', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              TextButton(onPressed: notifier.clear, child: const Text('Clear All')),
            ],
          ),
          ?top,
          const SizedBox(height: 8),
          chips('Rarity', filterOptions(steamRarities, items.map((i) => i.rarity), chosen.rarities),
              chosen.rarities, notifier.toggleRarity, dotColor: CS2Colors.fromRarity),
          chips('Weapon Type', filterOptions(steamItemTypes, items.map((i) => i.weaponType), chosen.types),
              chosen.types, notifier.toggleType),
          chips('Wear', steamWears, chosen.wears, notifier.toggleWear),
          const _Title('Collection'),
          const SizedBox(height: 8),
          _Box(
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => _CollectionPicker(filters: filters),
            ),
            child: Text(
              chosen.collections.isEmpty ? 'All Collections' : '${chosen.collections.length} selected',
              style: TextStyle(color: chosen.collections.isEmpty ? Colors.grey[500] : Colors.white),
            ),
          ),
          const SizedBox(height: 12),
          const _Title('Price Range'),
          const SizedBox(height: 4),
          _Box(
            child: DropdownButton<PriceRange?>(
              value: chosen.priceRange,
              isExpanded: true,
              isDense: true,
              underline: const SizedBox.shrink(),
              dropdownColor: Theme.of(context).colorScheme.surface,
              onChanged: notifier.setPriceRange,
              items: [
                const DropdownMenuItem(child: Text('Any Price')),
                for (final range in PriceRange.values)
                  DropdownMenuItem(value: range, child: Text(range.label)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: TextStyle(color: Colors.grey[400], fontSize: 13, fontWeight: FontWeight.w500),
      );
}

class _Box extends StatelessWidget {
  const _Box({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor,
            borderRadius: BorderRadius.circular(12),
          ),
          child: child,
        ),
      );
}

class _CollectionPicker extends ConsumerWidget {
  const _CollectionPicker({required this.filters});
  final ListFiltersProvider filters;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ChecklistDialog(
        hint: 'Search collections...',
        options: allCs2Collections,
        selected: ref.watch(filters.select((f) => f.collections)),
        onToggle: ref.read(filters.notifier).toggleCollection,
        onClear: ref.read(filters.notifier).clearCollections,
      );
}

/// A long list of options to tick, with a search box.
class ChecklistDialog extends StatefulWidget {
  const ChecklistDialog({
    super.key,
    required this.hint,
    required this.options,
    required this.selected,
    required this.onToggle,
    required this.onClear,
  });

  final String hint;
  final List<String> options;
  final Set<String> selected;
  final ValueChanged<String> onToggle;
  final VoidCallback onClear;

  @override
  State<ChecklistDialog> createState() => _ChecklistDialogState();
}

class _ChecklistDialogState extends State<ChecklistDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final option in widget.options)
        if (option.toLowerCase().contains(_query.toLowerCase())) option,
    ];
    return Dialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: SizedBox(
        width: double.maxFinite,
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                decoration: InputDecoration(
                  hintText: widget.hint,
                  prefixIcon: const Icon(Icons.search, size: 20),
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onChanged: (text) => setState(() => _query = text),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: shown.length,
                itemBuilder: (_, i) => CheckboxListTile(
                  title: Text(shown[i], style: const TextStyle(fontSize: 14)),
                  value: widget.selected.contains(shown[i]),
                  dense: true,
                  onChanged: (_) => widget.onToggle(shown[i]),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: widget.onClear, child: const Text('Clear')),
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
