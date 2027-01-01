import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Gives the user's Steam login, or null if there's none that works. [refused]
/// is one Steam just turned down.
typedef SteamLoginSource = Future<String?> Function({String? refused});

/// The login Steam's website gives the app when someone signs in. It's the
/// value of a cookie: their Steam ID, `||`, and a token.
///
/// It runs out after about a day. Browsers then get a new one without asking,
/// using a longer-lasting cookie from Steam's sign-in page ("Remember me").
/// The app's web view has that cookie too, so [renew] does the same.
class SteamWebLogin {
  SteamWebLogin({
    Future<String?> Function(String site)? readCookies,
    Future<void> Function(Uri page)? openHidden,
  }) : _readCookies = readCookies ?? _cookiesFor,
       _openHidden = openHidden ?? _openInHiddenWebView;

  final Future<String?> Function(String site) _readCookies;
  final Future<void> Function(Uri page) _openHidden;

  static const _cookieChannel = MethodChannel('com.deportfolio/cookies');
  static const _site = 'https://steamcommunity.com';
  static const _renewalSite = 'https://login.steampowered.com';

  /// Renews the login, then moves on to a page with almost nothing on it.
  static final _renewalPage =
      Uri.parse('$_renewalSite/jwt/refresh').replace(queryParameters: {'redir': '$_site/robots.txt'});

  /// [steamId]'s login in the web view, or null if it has none. Android only.
  Future<String?> read(String steamId) async {
    try {
      final cookies = await _readCookies(_site) ?? '';
      final login = RegExp('steamLoginSecure=([^;]+)').firstMatch(cookies)?.group(1);
      return login != null && _parts(login)?.first == steamId ? login : null;
    } catch (_) {
      return null;
    }
  }

  /// A new login for [steamId], or null if Steam wants them to sign in again.
  Future<String?> renew(String steamId) async {
    try {
      final cookies = await _readCookies(_renewalSite) ?? '';
      if (!cookies.contains('steamRefresh_steam=')) return null;
      await _openHidden(_renewalPage);
    } catch (e) {
      debugPrint('Could not renew the Steam login: $e');
    }
    final login = await read(steamId);
    return login == null || hasRunOut(login) ? null : login;
  }

  /// Whether [login] is past its time. False if it doesn't say.
  static bool hasRunOut(String login) {
    try {
      final token = _parts(login)!.last;
      final claims = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))));
      final end = DateTime.fromMillisecondsSinceEpoch((claims['exp'] as num).toInt() * 1000);
      return end.isBefore(DateTime.now().add(const Duration(minutes: 1)));
    } catch (_) {
      return false;
    }
  }

  static List<String>? _parts(String login) {
    final parts = Uri.decodeComponent(login).split('||');
    return parts.length == 2 ? parts : null;
  }

  static Future<String?> _cookiesFor(String site) =>
      _cookieChannel.invokeMethod<String>('getCookies', {'url': site});

  static Future<void> _openInHiddenWebView(Uri page) async {
    final arrived = Completer<void>();
    void finish() {
      if (!arrived.isCompleted) arrived.complete();
    }

    final view = WebViewController();
    await view.setJavaScriptMode(JavaScriptMode.unrestricted);
    await view.setNavigationDelegate(NavigationDelegate(
      onPageFinished: (url) {
        if (url.startsWith('$_site/')) finish();
      },
      onWebResourceError: (error) {
        if (error.isForMainFrame ?? true) finish();
      },
    ));
    await view.loadRequest(page);
    await arrived.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    // Using the view once more keeps it from being cleaned up while it loads.
    debugPrint('Steam login renewal ended at ${Uri.tryParse(await view.currentUrl() ?? '')?.path}');
  }
}
