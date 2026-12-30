import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/portfolio_history_provider.dart';
import '../providers/preferences_provider.dart';
import '../services/portfolio_history_service.dart';
import '../utils/money.dart';

enum _Line {
  total('Total', Color(0xFF3987E5)),
  inventory('Inventory', Color(0xFFD55181));

  const _Line(this.label, this.color);
  final String label;
  final Color color;

  double? valueOf(PortfolioTotal total) => switch (this) {
    _Line.total => total.steam,
    _Line.inventory => total.inventory,
  };
}

enum _Range {
  month('1M', 30),
  threeMonths('3M', 90),
  year('1Y', 365),
  all('All', null);

  const _Range(this.label, this.days);
  final String label;
  final int? days;
}

typedef _Day = ({DateTime date, PortfolioTotal total});

/// Your whole portfolio and your inventory over time, at Steam prices, from
/// the totals saved each day. Drag over it to read a day; tap a name to hide
/// its line, so the other one gets the full height.
class ValueChart extends ConsumerStatefulWidget {
  const ValueChart({super.key});

  @override
  ConsumerState<ValueChart> createState() => _ValueChartState();
}

class _ValueChartState extends ConsumerState<ValueChart> {
  _Range _range = _Range.all;
  final _shown = {..._Line.values};
  int? _touched;

  /// Whole days between two dates, also across a clock change.
  static double _daysBetween(DateTime a, DateTime b) =>
      DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays.toDouble();

  void _toggle(_Line line) => setState(() {
        if (!_shown.remove(line)) {
          _shown.add(line);
        } else if (_shown.isEmpty) {
          _shown.addAll(_Line.values.where((other) => other != line));
        }
      });

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(portfolioHistoryProvider).value ?? const {};
    if (saved.isEmpty) return const SizedBox.shrink();
    final hidden = ref.watch(hideAmountsProvider);

    final all = <_Day>[
      for (final MapEntry(:key, :value) in saved.entries) (date: DateTime.parse(key), total: value),
    ]..sort((a, b) => a.date.compareTo(b.date));
    final limit = _range.days;
    final days = [
      for (final day in all)
        if (limit == null || _daysBetween(day.date, all.last.date) <= limit) day,
    ];
    final touched = _touched != null && _touched! < days.length ? _touched : null;
    final muted = TextStyle(color: Colors.grey[500], fontSize: 12);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              children: [
                Text('Value over time', style: TextStyle(color: Colors.grey[400], fontSize: 13)),
                if (touched != null)
                  Text(DateFormat('MMM d, y').format(days[touched].date), style: muted),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 16,
              children: [
                for (final line in _Line.values)
                  _LegendEntry(
                    line: line,
                    value: line.valueOf(days[touched ?? days.length - 1].total),
                    isShown: _shown.contains(line),
                    hideAmount: hidden,
                    onTap: () => _toggle(line),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (days.length < 2)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  all.length < 2
                      ? 'The chart starts once there are two days. Each day you open the app adds one.'
                      : 'Only one saved day in this period.',
                  style: muted,
                ),
              )
            else ...[
              SizedBox(height: 170, child: _buildChart(days, hidden)),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(DateFormat('MMM d').format(days.first.date), style: muted),
                  Text(DateFormat('MMM d').format(days.last.date), style: muted),
                ],
              ),
            ],
            if (all.length > 1) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final range in _Range.values)
                    ChoiceChip(
                      label: Text(range.label, style: const TextStyle(fontSize: 12)),
                      selected: range == _range,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() {
                        _range = range;
                        _touched = null;
                      }),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildChart(List<_Day> days, bool hidden) {
    final values = [
      for (final day in days)
        for (final line in _shown) ?line.valueOf(day.total),
    ];
    if (values.isEmpty) {
      return Center(
        child: Text('No inventory values saved in this period.', style: TextStyle(color: Colors.grey[600])),
      );
    }
    final (minY, maxY, step) = _niceAxis(values.reduce(math.min), values.reduce(math.max));

    return LineChart(
      duration: Duration.zero,
      LineChartData(
        minX: 0,
        maxX: _daysBetween(days.first.date, days.last.date),
        minY: minY,
        maxY: maxY,
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: step,
          getDrawingHorizontalLine: (_) => FlLine(color: Colors.white.withAlpha(18), strokeWidth: 1),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          bottomTitles: const AxisTitles(),
          leftTitles: hidden
              ? const AxisTitles()
              : AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 52,
                    interval: step,
                    getTitlesWidget: (value, _) => Text(
                      NumberFormat.currency(symbol: '\$', decimalDigits: step < 1 ? 2 : 0).format(value),
                      style: TextStyle(color: Colors.grey[500], fontSize: 10),
                    ),
                  ),
                ),
        ),
        lineTouchData: LineTouchData(
          touchSpotThreshold: double.infinity, // anywhere on the chart picks the nearest day
          distanceCalculator: (touch, spot) => (touch.dx - spot.dx).abs(),
          // The names above the chart show the values instead of a tooltip.
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (spots) => [for (final _ in spots) null],
          ),
          getTouchedSpotIndicator: (bar, indexes) => [
            for (final _ in indexes)
              TouchedSpotIndicatorData(
                FlLine(color: Colors.white.withAlpha(60), strokeWidth: 1),
                FlDotData(getDotPainter: (_, _, _, _) => _dot(bar.color!)),
              ),
          ],
          getTouchLineEnd: (_, _) => double.infinity, // the full height
          touchCallback: (event, response) {
            final x = response?.lineBarSpots?.firstOrNull?.x;
            final day = event.isInterestedForInteractions && x != null
                ? days.indexWhere((day) => _daysBetween(days.first.date, day.date) == x)
                : null;
            if (day != _touched) setState(() => _touched = day);
          },
        ),
        lineBarsData: [
          for (final line in _Line.values)
            if (_shown.contains(line)) _bar(line, days),
        ],
      ),
    );
  }

  LineChartBarData _bar(_Line line, List<_Day> days) {
    final spots = [
      for (final day in days)
        if (line.valueOf(day.total) case final value?)
          FlSpot(_daysBetween(days.first.date, day.date), value),
    ];
    return LineChartBarData(
      spots: spots,
      color: line.color,
      barWidth: 2,
      isStrokeCapRound: true,
      // With few days, show which ones there are.
      dotData: FlDotData(
        show: spots.length <= 10,
        getDotPainter: (_, _, _, _) => _dot(line.color),
      ),
    );
  }

  static FlDotPainter _dot(Color color) => FlDotCirclePainter(
        radius: 4,
        color: color,
        strokeWidth: 2,
        strokeColor: const Color(0xFF1A1A2E), // the card, so dots stand apart
      );

  /// An axis around [low] to [high] in round steps.
  static (double, double, double) _niceAxis(double low, double high) {
    final span = math.max(high - low, math.max(high.abs() * 0.02, 0.05));
    final rough = span / 4;
    final power = math.pow(10, (math.log(rough) / math.ln10).floor()).toDouble();
    final step = [1, 2, 5, 10].map((n) => n * power).firstWhere((s) => s >= rough * 0.999);
    final minY = math.max(0.0, ((low - span * 0.05) / step).floor() * step);
    return (minY, ((high + span * 0.05) / step).ceil() * step, step);
  }
}

/// A line's name and value. Tapping it hides or shows the line.
class _LegendEntry extends StatelessWidget {
  const _LegendEntry({
    required this.line,
    required this.value,
    required this.isShown,
    required this.hideAmount,
    required this.onTap,
  });

  final _Line line;
  final double? value;
  final bool isShown;
  final bool hideAmount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      toggled: isShown,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Opacity(
          opacity: isShown ? 1 : 0.4,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: line.color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Text('${line.label} ', style: TextStyle(color: Colors.grey[400], fontSize: 13)),
                Text(
                  value == null ? '—' : money(value!, hidden: hideAmount),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
