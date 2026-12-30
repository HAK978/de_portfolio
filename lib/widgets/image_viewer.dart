import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

/// An item's picture on the full screen. Pinch or double-tap to zoom; close it
/// with a swipe down, the X or the back button.
class ImageViewer extends StatefulWidget {
  const ImageViewer({super.key, required this.imageUrl, required this.heroTag});

  final String imageUrl;
  final Object heroTag;

  /// Opens over everything, including the bottom bar.
  static Future<void> open(
    BuildContext context, {
    required String imageUrl,
    required Object heroTag,
  }) {
    return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
      barrierColor: Colors.black,
      pageBuilder: (_, _, _) => ImageViewer(imageUrl: imageUrl, heroTag: heroTag),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ));
  }

  @override
  State<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<ImageViewer> with SingleTickerProviderStateMixin {
  static const _doubleTapZoom = 3.0;

  final _view = TransformationController();
  late final AnimationController _zoom =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
  Animation<Matrix4>? _zoomSteps;
  Offset _doubleTapAt = Offset.zero;
  int _fingers = 0;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() => _view.value = _zoomSteps!.value);
  }

  @override
  void dispose() {
    _zoom.dispose();
    _view.dispose();
    super.dispose();
  }

  bool get _isZoomedIn => _view.value.getMaxScaleOnAxis() > 1.01;

  /// Zooms in on the spot you double-tapped, or back out.
  void _toggleZoom() {
    final target = _isZoomedIn
        ? Matrix4.identity()
        : (Matrix4.identity()
          ..translateByDouble(
            -_doubleTapAt.dx * (_doubleTapZoom - 1),
            -_doubleTapAt.dy * (_doubleTapZoom - 1),
            0,
            1,
          )
          ..scaleByDouble(_doubleTapZoom, _doubleTapZoom, 1, 1));
    _zoomSteps = Matrix4Tween(begin: _view.value, end: target)
        .animate(CurvedAnimation(parent: _zoom, curve: Curves.easeOut));
    _zoom.forward(from: 0);
  }

  void _close() => Navigator.of(context).pop();

  void _closeOnSwipeDown(ScaleEndDetails details) {
    final speed = details.velocity.pixelsPerSecond;
    if (_fingers == 1 && !_isZoomedIn && speed.dy > 500 && speed.dy > speed.dx.abs() * 2) {
      _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
            onDoubleTap: _toggleZoom,
            child: InteractiveViewer(
              transformationController: _view,
              maxScale: 6,
              onInteractionStart: (details) {
                _zoom.stop();
                _fingers = details.pointerCount;
              },
              onInteractionUpdate: (details) {
                if (details.pointerCount > _fingers) _fingers = details.pointerCount;
              },
              onInteractionEnd: _closeOnSwipeDown,
              child: SizedBox.expand(
                child: Hero(
                  tag: widget.heroTag,
                  child: CachedNetworkImage(
                    imageUrl: widget.imageUrl,
                    fit: BoxFit.contain,
                    // Steam's pictures are small, so smooth them when enlarged.
                    filterQuality: FilterQuality.high,
                    placeholder: (_, _) => const Center(child: CircularProgressIndicator()),
                    errorWidget: (_, _, _) =>
                        const Icon(Icons.broken_image, size: 64, color: Colors.white24),
                  ),
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: Material(
              type: MaterialType.transparency,
              child: IconButton(
                icon: const Icon(Icons.close),
                color: Colors.white,
                tooltip: 'Close',
                onPressed: _close,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
