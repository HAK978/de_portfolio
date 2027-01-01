import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/cs2_item.dart';
import '../providers/listing_picture_provider.dart';
import '../services/listing_picture_service.dart';

/// An item's picture on the full screen. Pinch or double-tap to zoom; close it
/// with a swipe down, the X or the back button.
///
/// It opens with the picture from the item page. For skins, a larger one takes
/// its place once it has loaded.
class ImageViewer extends ConsumerStatefulWidget {
  const ImageViewer({super.key, required this.item, required this.heroTag});

  final CS2Item item;
  final Object heroTag;

  /// Opens over everything, including the bottom bar.
  static Future<void> open(
    BuildContext context, {
    required CS2Item item,
    required Object heroTag,
  }) {
    return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
      barrierColor: Colors.black,
      pageBuilder: (_, _, _) => ImageViewer(item: item, heroTag: heroTag),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ));
  }

  @override
  ConsumerState<ImageViewer> createState() => _ImageViewerState();
}

/// How the search for a larger picture is going.
enum _LargePicture { none, loading, shown, unavailable }

class _ImageViewerState extends ConsumerState<ImageViewer> with SingleTickerProviderStateMixin {
  static const _doubleTapZoom = 3.0;

  final _view = TransformationController();
  late final AnimationController _zoom =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
  Animation<Matrix4>? _zoomSteps;
  Offset _doubleTapAt = Offset.zero;
  int _fingers = 0;

  var _large = _LargePicture.none;
  ImageProvider? _largeImage;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() => _view.value = _zoomSteps!.value);
    if (ListingPictureService.mayHave(widget.item)) {
      _large = _LargePicture.loading;
      unawaited(_loadLarge());
    }
  }

  Future<void> _loadLarge() async {
    final pictures = ref.read(listingPictureServiceProvider);
    Object? problem;
    ImageProvider? image;
    try {
      final file = await pictures.find(widget.item);
      if (file != null && mounted) {
        image = FileImage(file);
        await precacheImage(image, context, onError: (error, _) => problem = error);
      }
    } catch (e) {
      problem = e;
    }
    if (problem != null) debugPrint('No large picture of ${widget.item.marketHashName}: $problem');
    if (!mounted) return;
    setState(() {
      _large = problem != null || image == null ? _LargePicture.unavailable : _LargePicture.shown;
      if (_large == _LargePicture.shown) _largeImage = image;
    });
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
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _fade(
                    visible: _largeImage == null,
                    child: Hero(
                      tag: widget.heroTag,
                      child: CachedNetworkImage(
                        imageUrl: widget.item.imageUrl,
                        fit: BoxFit.contain,
                        // Steam's pictures are small, so smooth them when enlarged.
                        filterQuality: FilterQuality.high,
                        placeholder: (_, _) => const Center(child: CircularProgressIndicator()),
                        errorWidget: (_, _, _) =>
                            const Icon(Icons.broken_image, size: 64, color: Colors.white24),
                      ),
                    ),
                  ),
                  _fade(
                    visible: _largeImage != null,
                    child: _largeImage == null
                        ? const SizedBox.shrink()
                        : Image(image: _largeImage!, fit: BoxFit.contain, filterQuality: FilterQuality.high),
                  ),
                ],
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
        if (_caption case final caption?)
          SafeArea(
            minimum: const EdgeInsets.all(24),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Material(
                type: MaterialType.transparency,
                child: Text(
                  caption,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ),
            ),
          ),
      ],
    );
  }

  static Widget _fade({required bool visible, required Widget child}) => AnimatedOpacity(
    opacity: visible ? 1 : 0,
    duration: const Duration(milliseconds: 250),
    child: child,
  );

  String? get _caption => switch (_large) {
    _LargePicture.none => null,
    _LargePicture.loading => 'Loading a sharper picture...',
    _LargePicture.shown => 'This is another copy with the same wear. Yours can have a different pattern or stickers.',
    _LargePicture.unavailable => 'No sharper picture right now',
  };
}
