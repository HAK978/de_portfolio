import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/preferences_provider.dart';
import '../providers/purchases_provider.dart';
import 'paid_card.dart';

/// The total profit on Home. Opens the Profit page.
class ProfitTile extends ConsumerWidget {
  const ProfitTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final total = ref.watch(totalProfitProvider);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/profit'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
          child: Row(
            children: [
              const Text('Profit', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  total == null
                      ? 'See what you made since buying'
                      : profitText(total, hidden: ref.watch(hideAmountsProvider)),
                  textAlign: TextAlign.right,
                  style: total == null
                      ? TextStyle(color: Colors.grey[400], fontSize: 13)
                      : TextStyle(fontWeight: FontWeight.w700, color: profitColor(total.dollars)),
                ),
              ),
              Icon(Icons.chevron_right, color: Colors.grey[500]),
            ],
          ),
        ),
      ),
    );
  }
}
