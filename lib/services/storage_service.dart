import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/cs2_item.dart';

/// Whether the API key is safe to send to [url]: encrypted, or a server on this
/// device or your own network.
bool isSafeStorageUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return false;
  return uri.scheme == 'https' ||
      uri.scheme == 'http' &&
          (uri.host == 'localhost' ||
              RegExp(r'^(127|10|192\.168|172\.(1[6-9]|2\d|3[01]))\.[\d.]+$').hasMatch(uri.host));
}

/// Client for the storage service (storage-service/ in this repo), which
/// stays logged in to Steam on a small GCE VM and reads storage-unit
/// contents from the CS2 Game Coordinator.
///
/// It's served over HTTPS (Caddy) and every request carries the
/// X-Api-Key header. The HTTP client is injectable for tests.
class StorageService {
  final String baseUrl;
  final String? apiKey;

  StorageService({required this.baseUrl, this.apiKey, http.Client? client})
      : _client = client;

  final http.Client? _client;

  Future<http.Response> _get(String path, Duration timeout) {
    final uri = Uri.parse('$baseUrl$path');
    return (_client?.get(uri, headers: _headers) ?? http.get(uri, headers: _headers))
        .timeout(timeout);
  }

  Map<String, String> get _headers => {
    if (apiKey != null && apiKey!.isNotEmpty) 'X-Api-Key': apiKey!,
  };

  /// Pull the VM's `error` field out of a non-200 response body so the
  /// UI can show "Real Steam client is playing CS2" instead of an
  /// opaque "(503)". Falls back to the status code if the body isn't
  /// JSON or doesn't carry an `error` key.
  Exception _errorFromResponse(http.Response response, String label) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic>) {
        final msg = body['error'];
        if (msg is String && msg.isNotEmpty) {
          return Exception(msg);
        }
      }
    } catch (_) {}
    return Exception('$label (${response.statusCode})');
  }

  /// Check if the service is running and connected to GC.
  Future<StorageStatus> getStatus() async {
    try {
      final response = await _get('/status', const Duration(seconds: 5));

      // Distinguish "wrong API key" from "no service at all" so the
      // ConnectionBar can prompt the user to fix the key instead of
      // troubleshooting an unreachable VM.
      if (response.statusCode == 401) {
        return const StorageStatus(
          reachable: true,
          unauthorized: true,
        );
      }

      if (response.statusCode != 200) {
        return const StorageStatus(reachable: false);
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return StorageStatus(
        reachable: true,
        ready: data['ready'] as bool? ?? false,
        ownerInGame: data['ownerInGame'] as bool? ?? false,
        displayName: data['displayName'] as String? ?? '',
        steamId: data['steamId'] as String?,
      );
    } catch (e) {
      debugPrint('StorageService: status check failed — $e');
      return const StorageStatus(reachable: false);
    }
  }

  /// Fetch the list of storage units (caskets) from inventory.
  Future<List<CasketInfo>> getCaskets() async {
    // 30s allows for the VM's cold GC-connect path: gamesPlayed([730])
    // → waitForGC (up to ~15s) → waitForInventory (up to ~10s).
    final response = await _get('/caskets', const Duration(seconds: 30));

    if (response.statusCode != 200) {
      throw _errorFromResponse(response, 'Failed to fetch caskets');
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final caskets = data['caskets'] as List<dynamic>;

    return caskets.map((c) {
      final map = c as Map<String, dynamic>;
      return CasketInfo(
        casketId: map['casketId'] as String,
        name: map['name'] as String? ?? 'Storage Unit',
        itemCount: map['itemCount'] as int? ?? 0,
      );
    }).toList();
  }

  /// Fetch the contents of a specific storage unit.
  /// Returns resolved items with names, images, rarity, etc.
  Future<List<CS2Item>> getCasketContents(String casketId) async {
    // 125s — 15s buffer over the server's 110s casket-contents timeout
    // so the server fires first with a clear "GC was slow" message
    // instead of the client throwing a generic TimeoutException.
    final response = await _get('/storage/$casketId', const Duration(seconds: 125));

    if (response.statusCode != 200) {
      throw _errorFromResponse(response, 'Failed to fetch casket contents');
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final items = data['items'] as List<dynamic>;

    return items.map((item) {
      final map = item as Map<String, dynamic>;
      return _parseStorageItem(map);
    }).toList();
  }

  /// Converts a storage item from the Node.js service into a CS2Item.
  CS2Item _parseStorageItem(Map<String, dynamic> map) {
    return CS2Item(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? 'Unknown',
      weaponType: map['type'] as String? ?? 'Other',
      skinName: _extractSkinName(map['name'] as String? ?? ''),
      wear: map['wear'] as String?,
      rarity: map['rarity'] as String? ?? 'Consumer Grade',
      rarityColor: map['rarityColor'] as String? ?? '#b0c3d9',
      isStatTrak: map['isStatTrak'] as bool? ?? false,
      isSouvenir: map['isSouvenir'] as bool? ?? false,
      currentPrice: 0,
      quantity: 1,
      location: 'storage',
      imageUrl: map['imageUrl'] as String? ?? '',
      marketHashName: map['marketHashName'] as String? ?? map['name'] as String? ?? '',
      collection: map['collection'] as String?,
      copies: [
        if (map['paintWear'] case final num float)
          ItemCopy(float.toDouble(), pattern: (map['paintSeed'] as num?)?.toInt()),
      ],
    );
  }

  String _extractSkinName(String name) {
    final pipeIdx = name.indexOf(' | ');
    if (pipeIdx > 0) return name.substring(pipeIdx + 3);
    return '';
  }
}

/// Connection status of the storage service.
class StorageStatus {
  final bool reachable;
  /// Whether the server can read storage units right now. It only joins CS2
  /// when asked, so being out of the game is normal.
  final bool ready;
  /// The server stays out of the way while its owner is in a game.
  final bool ownerInGame;
  final String displayName;
  /// SteamID64 of the account the VM is logged in to (null on older servers).
  final String? steamId;
  /// True when the VM responded with 401 (wrong/missing API key). Lets
  /// the UI show a distinct message instead of generic "unreachable".
  final bool unauthorized;

  const StorageStatus({
    required this.reachable,
    this.ready = false,
    this.ownerInGame = false,
    this.displayName = '',
    this.steamId,
    this.unauthorized = false,
  });

  bool get isReady => reachable && ready;
}

/// Metadata about a storage unit before fetching its contents.
class CasketInfo {
  final String casketId;
  final String name;
  final int itemCount;

  const CasketInfo({
    required this.casketId,
    required this.name,
    required this.itemCount,
  });
}
