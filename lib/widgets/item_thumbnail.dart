import 'package:material_ui/material_ui.dart';

/// An item's small picture in a list, sharp at the size it's shown.
///
/// Uses a plain network image instead of CachedNetworkImage, which is much
/// heavier when scrolling through hundreds of items.
class ItemThumbnail extends StatelessWidget {
  const ItemThumbnail(this.imageUrl, {super.key, required this.width, required this.height});

  final String imageUrl;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final missing = Icon(Icons.broken_image, color: Colors.white24, size: height * 0.42);
    // Twice as many pixels as the screen shows. Drawing scales them down, which
    // looks sharper than one pixel each and smoother than loading it that small.
    final pixelsPerUnit = MediaQuery.devicePixelRatioOf(context) * 2;
    return SizedBox(
      width: width,
      height: height,
      child: imageUrl.isEmpty
          ? missing
          : Image(
              image: ResizeImage(
                NetworkImage(imageUrl),
                width: (width * pixelsPerUnit).round(),
                height: (height * pixelsPerUnit).round(),
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => missing,
              // Nothing while loading, which avoids rebuilding a placeholder.
              loadingBuilder: (_, child, progress) => progress == null ? child : const SizedBox.shrink(),
            ),
    );
  }
}
