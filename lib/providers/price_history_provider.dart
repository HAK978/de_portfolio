import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/price_history_service.dart';
import '../services/secure_setting.dart';
import '../services/steam_market_service.dart';
import '../services/steam_web_login.dart';
import 'inventory_provider.dart';

final steamWebLoginProvider = Provider<SteamWebLogin>((ref) => SteamWebLogin());

final _steamLoginSourceProvider = Provider<SteamLoginSource>(
  (ref) => ({refused}) => ref.read(steamLoginCookieProvider.notifier).current(refused: refused),
);

final steamMarketProvider = Provider<SteamMarketService>(
  (ref) => SteamMarketService(login: ref.watch(_steamLoginSourceProvider)),
);

/// The user's login on Steam's website, which price charts use. It's a live
/// session, so it's kept in secure storage (migrated from the plaintext file
/// older builds used).
final steamLoginCookieProvider =
    NotifierProvider<SteamLoginCookieNotifier, String>(
  SteamLoginCookieNotifier.new,
);

class SteamLoginCookieNotifier extends SecureSettingNotifier {
  static const _pauseBetweenRenewals = Duration(minutes: 10);

  DateTime? _lastRenewal;
  Future<String?>? _renewing;

  @override
  SecureSetting get setting => Secrets.steamLoginCookie;

  /// A login that Steam should accept, renewed first if it ran out. Null if the
  /// user would have to sign in again. [refused] is one Steam just turned down.
  Future<String?> current({String? refused}) async {
    await loaded;
    if (state.isNotEmpty && state != refused && !SteamWebLogin.hasRunOut(state)) return state;
    return _renewing ??= _renew(refused).whenComplete(() => _renewing = null);
  }

  Future<String?> _renew(String? refused) async {
    final steamId = ref.read(steamIdProvider);
    if (steamId.isEmpty) return null;
    final last = _lastRenewal;
    if (last != null && DateTime.now().difference(last) < _pauseBetweenRenewals) return null;
    _lastRenewal = DateTime.now();

    final login = await ref.read(steamWebLoginProvider).renew(steamId);
    final sameUser = ref.mounted && ref.read(steamIdProvider) == steamId;
    if (!sameUser || login == null || login == refused) return null;
    set(login);
    return login;
  }
}

final priceHistoryServiceProvider = Provider<PriceHistoryService>((ref) {
  return PriceHistoryService(
    login: ref.watch(_steamLoginSourceProvider),
    market: ref.watch(steamMarketProvider),
  );
});

/// Whether Steam accepts the user's login, after renewing it if it ran out.
/// Null if there's none.
final steamSessionValidProvider = FutureProvider<bool?>((ref) async {
  final login = ref.watch(steamLoginCookieProvider);
  if (login.isEmpty) return null;
  return ref.read(priceHistoryServiceProvider).isLoginAccepted();
}, retry: (_, _) => null);

/// An item's price history, by market hash name. One that came from Steam stays
/// loaded; an older copy or a failure is asked for again next time.
final priceHistoryProvider = FutureProvider.autoDispose.family<PriceHistory, String>(
  (ref, marketHashName) async {
    final history = await ref.watch(priceHistoryServiceProvider).fetchHistory(marketHashName);
    if (history.savedAt == null && ref.mounted) ref.keepAlive();
    return history;
  },
  retry: (_, _) => null,
);
