import 'package:material_ui/material_ui.dart';

/// The five wears on the 0 to 1 float scale. Each one ends where the next
/// begins.
enum _Wear {
  factoryNew('FN', 0.07, Color(0xFF4CAF50)),
  minimalWear('MW', 0.15, Color(0xFF8BC34A)),
  fieldTested('FT', 0.38, Color(0xFFFFC107)),
  wellWorn('WW', 0.45, Color(0xFFFF9800)),
  battleScarred('BS', 1, Color(0xFFF44336));

  const _Wear(this.label, this.end, this.color);
  final String label;
  final double end;
  final Color color;

  double get start => index == 0 ? 0 : values[index - 1].end;
}

/// Shows where one or more floats fall between Factory New and Battle-Scarred.
class FloatBar extends StatelessWidget {
  const FloatBar({super.key, required this.floats});

  final List<double> floats;

  static const _barTop = 7.0;
  static const _barHeight = 8.0;
  static const _markerWidth = 10.0;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Float ${floats.map((f) => f.toStringAsFixed(3)).join(', ')} '
          'on a scale from 0, Factory New, to 1, Battle-Scarred',
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return SizedBox(
            height: 32,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final wear in _Wear.values) ...[
                  Positioned(
                    left: wear.start * width,
                    width: (wear.end - wear.start) * width,
                    top: _barTop,
                    height: _barHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: wear.color.withAlpha(190),
                        borderRadius: BorderRadius.horizontal(
                          left: Radius.circular(wear.index == 0 ? 4 : 0),
                          right: Radius.circular(wear.end == 1 ? 4 : 0),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: wear.start * width,
                    width: (wear.end - wear.start) * width,
                    top: _barTop + _barHeight + 3,
                    child: Text(
                      wear.label,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.visible,
                      style: TextStyle(color: Colors.grey[500], fontSize: 9),
                    ),
                  ),
                ],
                for (final float in floats)
                  Positioned(
                    left: float.clamp(0, 1) * width - _markerWidth / 2,
                    top: 0,
                    child: const CustomPaint(size: Size(_markerWidth, 7), painter: _Marker()),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A small triangle pointing down at the bar.
class _Marker extends CustomPainter {
  const _Marker();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..lineTo(size.width, 0)
        ..lineTo(size.width / 2, size.height)
        ..close(),
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_Marker oldDelegate) => false;
}
