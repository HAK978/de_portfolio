import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/cs2_item.dart';
import '../providers/purchases_provider.dart';

/// Asks what one copy of [item] cost, and saves it.
Future<void> askWhatWasPaid(BuildContext context, CS2Item item) =>
    showDialog<void>(context: context, builder: (_) => _PaidDialog(item: item));

class _PaidDialog extends ConsumerStatefulWidget {
  const _PaidDialog({required this.item});

  final CS2Item item;

  @override
  ConsumerState<_PaidDialog> createState() => _PaidDialogState();
}

class _PaidDialogState extends ConsumerState<_PaidDialog> {
  late final double? _before =
      ref.read(purchasesProvider).asData?.value.typedIn[widget.item.marketHashName];
  late final _field = TextEditingController(text: _before?.toStringAsFixed(2));
  String? _problem;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _save() {
    final price = double.tryParse(_field.text.trim().replaceAll(',', '.'));
    if (price == null || !price.isFinite || price < 0) {
      setState(() => _problem = 'Enter a price, like 12.50');
      return;
    }
    _close(price);
  }

  void _close(double? price) {
    ref.read(purchasesProvider.notifier).setPaid(widget.item.marketHashName, price);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final owned = widget.item.quantity;
    return AlertDialog(
      title: const Text('What did you pay?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.item.displayName, style: TextStyle(color: Colors.grey[400])),
          const SizedBox(height: 16),
          TextField(
            controller: _field,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9.,]'))],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              labelText: 'Price for one, in dollars',
              prefixText: r'$ ',
              errorText: _problem,
              helperText: owned > 1 ? 'Counts for all $owned you have' : 'Enter 0 if it was free',
            ),
          ),
        ],
      ),
      actions: [
        if (_before != null) TextButton(onPressed: () => _close(null), child: const Text('Remove')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
