import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/preferences_provider.dart';
import '../theme/app_theme.dart';
import '../utils/money.dart';

/// Value breakdown for a single source (inventory or a storage unit).
class PortfolioSource {
  final String label;
  final IconData icon;
  final double steamValue;
  final double csfloatValue;
  final double? buffValue; // null if nothing is listed there
  final int itemCount;

  const PortfolioSource({
    required this.label,
    required this.icon,
    required this.steamValue,
    required this.csfloatValue,
    required this.buffValue,
    required this.itemCount,
  });
}

/// Expandable total card — collapsed shows total, tap to reveal breakdown.
/// Holding it, or tapping the eye, hides every amount on it.
class PortfolioSummaryV2 extends ConsumerStatefulWidget {
  final double totalSteamValue;
  final double totalCsfloatValue;
  final double? totalBuffValue;

  /// Null if it isn't known yet.
  final ({double dollars, double percent})? change24h;
  final int totalItems;
  final List<PortfolioSource> sources;

  const PortfolioSummaryV2({
    super.key,
    required this.totalSteamValue,
    required this.totalCsfloatValue,
    required this.totalBuffValue,
    required this.change24h,
    required this.totalItems,
    required this.sources,
  });

  @override
  ConsumerState<PortfolioSummaryV2> createState() => _PortfolioSummaryV2State();
}

class _PortfolioSummaryV2State extends ConsumerState<PortfolioSummaryV2> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final hidden = ref.watch(hideAmountsProvider);
    final toggleHidden = ref.read(hideAmountsProvider.notifier).toggle;
    final change = widget.change24h;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        onLongPress: toggleHidden,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Total row ──
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total Portfolio',
                          style: TextStyle(color: Colors.grey[400], fontSize: 13),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          money(widget.totalSteamValue, hidden: hidden),
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (change != null) ...[
                          Text(
                            hidden
                                ? '${signedPercent(change.percent)} in 24h'
                                : '${signedMoney(change.dollars)} '
                                    '(${signedPercent(change.percent)}) in 24h',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: change.dollars.abs() < 0.005
                                  ? Colors.grey[400]
                                  : change.dollars > 0
                                      ? Colors.greenAccent
                                      : Colors.redAccent,
                            ),
                          ),
                          const SizedBox(height: 4),
                        ],
                        if (widget.totalCsfloatValue > 0) ...[
                          const SizedBox(height: 2),
                          Text(
                            'CSFloat ${money(widget.totalCsfloatValue, hidden: hidden)}',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: Colors.blueAccent[100],
                            ),
                          ),
                        ],
                        if (widget.totalBuffValue case final buff?) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Buff163 ${money(buff, hidden: hidden)}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: MarketColors.buff,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(hidden ? Icons.visibility_off : Icons.visibility),
                        iconSize: 20,
                        color: Colors.grey[500],
                        visualDensity: VisualDensity.compact,
                        tooltip: hidden ? 'Show amounts' : 'Hide amounts',
                        onPressed: toggleHidden,
                      ),
                      // Expand/collapse chevron
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          Icons.keyboard_arrow_down,
                          color: Colors.grey[500],
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              // ── Item count ──
              const SizedBox(height: 8),
              Text(
                '${widget.totalItems} items across ${widget.sources.length} ${widget.sources.length == 1 ? 'source' : 'sources'}',
                style: TextStyle(color: Colors.grey[500], fontSize: 13),
              ),

              // ── Expandable breakdown ──
              AnimatedCrossFade(
                firstChild: const SizedBox.shrink(),
                secondChild: _buildBreakdown(hidden: hidden),
                crossFadeState:
                    _expanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                duration: const Duration(milliseconds: 200),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Three equal columns, so three markets fit on a narrow phone.
  Widget _columns(List<Widget> cells) =>
      Row(children: [for (final cell in cells) Expanded(child: cell)]);

  Widget _buildBreakdown({required bool hidden}) {
    final csfloatColor = Colors.blueAccent[100]!;

    Widget header(String market, Color color) => Text(
          market,
          textAlign: TextAlign.right,
          style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
        );

    Widget amount(double? value, Color color) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            value == null ? '—' : money(value, hidden: hidden),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: value == null ? Colors.grey[700] : color,
            ),
          ),
        );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 10),
          child: Divider(color: Colors.grey[800], height: 1),
        ),
        _columns([
          header('Steam', Colors.grey[500]!),
          header('CSFloat', csfloatColor.withValues(alpha: 0.7)),
          header('Buff163', MarketColors.buff.withValues(alpha: 0.7)),
        ]),
        for (final source in widget.sources)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              children: [
                Row(
                  children: [
                    Icon(source.icon, size: 16, color: Colors.grey[500]),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        source.label,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${source.itemCount} items',
                      style: TextStyle(color: Colors.grey[600], fontSize: 11),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _columns([
                  amount(source.steamValue, Colors.white),
                  amount(source.csfloatValue > 0 ? source.csfloatValue : null, csfloatColor),
                  amount(source.buffValue, MarketColors.buff),
                ]),
              ],
            ),
          ),
      ],
    );
  }
}
