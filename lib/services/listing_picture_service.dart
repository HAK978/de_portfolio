import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../models/cs2_item.dart';
import '../utils/safe_file.dart';
import 'steam_market_service.dart';

/// Finds Steam's large pictures of skins, which are 1920 pixels wide instead of
/// 512, and keeps them on the phone.
///
/// Steam only makes them for items that are for sale, so a picture shows
/// someone else's copy: the same skin and wear, but its own pattern and
/// stickers.
class ListingPictureService {
  ListingPictureService({required this.market, Future<Uint8List> Function(Uri picture)? convert})
      : _convert = convert ?? _convertInWebView;

  final SteamMarketService market;
  final Future<Uint8List> Function(Uri picture) _convert;

  static const _askAgainAfter = Duration(days: 1);

  /// Whether Steam makes large pictures of things like [item].
  static bool mayHave(CS2Item item) => item.wear != null;

  /// A large picture of a copy like [item], or null if none is for sale.
  Future<File?> find(CS2Item item) async {
    if (!mayHave(item)) return null;
    final file = await _fileFor(item);
    if (file.existsSync()) {
      if (file.lengthSync() > 0) return file;
      // An empty file means there was none when it was written.
      if (DateTime.now().difference(file.lastModifiedSync()) < _askAgainAfter) return null;
    }

    final answer = await market.ask('QueryListingsForItem', [
      {
        'appid': 730,
        'strItemName': item.marketHashName,
        'disableGrouping': true, // just this wear
        'filters': <String, Object>{},
        'accessoryFilters': <String, Object>{},
        'propertyFilters': <String, Object>{},
        'start': 0,
      },
    ], signedIn: true);
    // 1 is OK. Anything else, such as 10 for "busy", also comes without
    // listings, but that doesn't mean there are none.
    if (answer is! Map<String, dynamic> || answer['eResult'] != 1) throw const SteamBusyException();
    final picture = _mostAlike(answer['listings'] as List<dynamic>? ?? const [], item);
    final bytes = picture == null ? const <int>[] : await _convert(picture);
    await file.parent.create(recursive: true);
    await writeWholeBytes(file, bytes);
    return picture == null ? null : file;
  }

  /// Names can have characters that file names can't, so this uses a hash.
  static Future<File> _fileFor(CS2Item item) async {
    final folder = await getApplicationCacheDirectory();
    return File('${folder.path}/large_pictures/${sha1.convert(utf8.encode(item.marketHashName))}');
  }

  /// The picture of the copy with the fewest stickers, and then the float
  /// closest to [item]'s.
  static Uri? _mostAlike(List<dynamic> listings, CS2Item item) {
    final copies = <({Uri picture, int stickers, double wearGap})>[];
    for (final listing in listings) {
      // The first picture has the same angle as the one in the inventory.
      if (listing case {
        'enhanced_appearances': [{'url': final String address}, ...],
        'asset': final Map<String, dynamic> copy,
      }) {
        final picture = Uri.tryParse(address);
        if (picture == null || picture.scheme != 'https' || !picture.host.endsWith('.steamstatic.com')) continue;
        final float = _floatOf(copy);
        final mine = item.floatValue;
        copies.add((
          picture: picture,
          stickers: (copy['asset_accessories'] as List<dynamic>?)?.length ?? 0,
          wearGap: float == null || mine == null ? 0 : (float - mine).abs(),
        ));
      }
    }
    if (copies.isEmpty) return null;
    return copies.reduce((best, copy) {
      final order = copy.stickers.compareTo(best.stickers);
      return order < 0 || (order == 0 && copy.wearGap < best.wearGap) ? copy : best;
    }).picture;
  }

  static double? _floatOf(Map<String, dynamic> copy) {
    for (final property in copy['asset_properties'] as List<dynamic>? ?? const []) {
      if (property['propertyid'] == 2) return double.tryParse('${property['float_value']}');
    }
    return null;
  }

  /// Downloads [picture] and turns it into a format Flutter can draw.
  ///
  /// Steam's are AVIF with 10 bits per color, which Flutter shows in the wrong
  /// colors and without transparency. The phone's web view reads them properly.
  static Future<Uint8List> _convertInWebView(Uri picture) async {
    final converted = Completer<String>();
    final view = WebViewController();
    await view.setJavaScriptMode(JavaScriptMode.unrestricted);
    await view.addJavaScriptChannel('Converted', onMessageReceived: (message) {
      if (!converted.isCompleted) converted.complete(message.message);
    });
    await view.loadHtmlString('''
      <script>
        const picture = new Image();
        picture.crossOrigin = 'anonymous';
        picture.onload = () => {
          const canvas = document.createElement('canvas');
          canvas.width = picture.naturalWidth;
          canvas.height = picture.naturalHeight;
          canvas.getContext('2d').drawImage(picture, 0, 0);
          Converted.postMessage(canvas.toDataURL('image/webp', 0.92));
        };
        picture.onerror = () => Converted.postMessage('');
        picture.src = ${jsonEncode('$picture')};
      </script>
    ''');
    final answer = await converted.future.timeout(const Duration(seconds: 30));
    // Using the view once more keeps it from being cleaned up while it works.
    await view.removeJavaScriptChannel('Converted');
    if (!answer.startsWith('data:image/')) throw const FormatException('The picture could not be read.');
    return base64Decode(answer.substring(answer.indexOf(',') + 1));
  }
}
