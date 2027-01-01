// Keeping the user's Steam website login going: it runs out after about a day,
// and price charts need it.

import 'dart:async';
import 'dart:convert';

import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/price_history_provider.dart';
import 'package:de_portfolio/services/steam_web_login.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// A login like Steam's for [steamId] that runs out [left] from now.
String login(Duration left, {String steamId = owner, String id = ''}) {
  String part(Object json) => base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final end = DateTime.now().add(left).millisecondsSinceEpoch ~/ 1000;
  return Uri.encodeComponent('$steamId||${part({'alg': 'EdDSA'})}.${part({'exp': end, 'id': id})}.signature');
}

/// A web view whose cookie changes to [afterRenewal] once a page was opened.
class FakeWebView {
  FakeWebView({this.cookie, this.afterRenewal, this.remembered = true});

  String? cookie;
  String? afterRenewal;
  final bool remembered;
  final opened = <Uri>[];
  Completer<void>? loading;

  late final login = SteamWebLogin(
    readCookies: (site) async => switch (site) {
      'https://login.steampowered.com' => remembered ? 'steamRefresh_steam=longer-lasting' : null,
      'https://steamcommunity.com' when cookie != null => 'sessionid=1; steamLoginSecure=$cookie; timezone=0',
      _ => null,
    },
    openHidden: (page) async {
      opened.add(page);
      await loading?.future;
      cookie = afterRenewal;
    },
  );
}

void main() {
  const day = Duration(days: 1);

  group('a login', () {
    test('knows when it has run out', () {
      expect(SteamWebLogin.hasRunOut(login(day)), isFalse);
      expect(SteamWebLogin.hasRunOut(login(-day)), isTrue);
      expect(SteamWebLogin.hasRunOut(login(const Duration(seconds: 5))), isTrue); // before the answer is in
      for (final unclear in ['cookie', '$owner||token', '$owner||a.b.c', '%', '']) {
        expect(SteamWebLogin.hasRunOut(unclear), isFalse, reason: unclear);
      }
    });

    test('is only read for the right account', () async {
      final mine = login(day);
      expect(await FakeWebView(cookie: mine).login.read(owner), mine);
      expect(await FakeWebView(cookie: mine).login.read('76561198000000002'), isNull);
      expect(await FakeWebView().login.read(owner), isNull);
      expect(await SteamWebLogin(readCookies: (_) => throw UnsupportedError('not on iOS')).read(owner), isNull);
    });

    test('is renewed on Steam\'s own page', () async {
      final web = FakeWebView(cookie: login(-day), afterRenewal: login(day));
      expect(await web.login.renew(owner), web.afterRenewal);
      expect('${web.opened.single}',
          'https://login.steampowered.com/jwt/refresh?redir=https%3A%2F%2Fsteamcommunity.com%2Frobots.txt');
    });

    test('isn\'t renewed if Steam wants a new sign-in, or can\'t be reached', () async {
      for (final after in [null, login(-day), login(day, steamId: '76561198000000002')]) {
        expect(await FakeWebView(cookie: login(-day), afterRenewal: after).login.renew(owner), isNull);
      }
      final offline = SteamWebLogin(
        readCookies: (_) async => 'steamRefresh_steam=longer-lasting',
        openHidden: (_) => throw Exception('offline'),
      );
      expect(await offline.renew(owner), isNull);
    });

    test('isn\'t renewed without "Remember me", which would only take time', () async {
      final web = FakeWebView(cookie: login(-day), afterRenewal: login(day), remembered: false);
      expect(await web.login.renew(owner), isNull);
      expect(web.opened, isEmpty);
    });
  });

  group('the saved login', () {
    late FakeWebView web;
    late ProviderContainer app;
    late SteamLoginCookieNotifier saved;

    void start({String? cookie, String? afterRenewal}) {
      TestWidgetsFlutterBinding.ensureInitialized();
      useTempFiles();
      web = FakeWebView(cookie: cookie, afterRenewal: afterRenewal);
      app = ProviderContainer(overrides: [steamWebLoginProvider.overrideWithValue(web.login)]);
      addTearDown(app.dispose);
      app.read(steamIdProvider.notifier).set(owner);
      saved = app.read(steamLoginCookieProvider.notifier);
      if (cookie != null) saved.set(cookie);
    }

    test('is used as it is while it lasts', () async {
      final mine = login(day);
      start(cookie: mine);
      expect(await saved.current(), mine);
      expect(web.opened, isEmpty);
    });

    test('is renewed and saved once it runs out, once for everyone waiting', () async {
      start(cookie: login(-day), afterRenewal: login(day));
      web.loading = Completer();
      final waiting = Future.wait([saved.current(), saved.current(), saved.current()]);
      await pumpEventQueue();
      web.loading!.complete();
      expect(await waiting, everyElement(web.afterRenewal));
      expect(web.opened, hasLength(1));
      expect(app.read(steamLoginCookieProvider), web.afterRenewal);
    });

    test('is renewed early if Steam turned it down', () async {
      final mine = login(day, id: 'old');
      start(cookie: mine, afterRenewal: login(day, id: 'new'));
      expect(await saved.current(refused: mine), web.afterRenewal);
      // A second refusal right after doesn't start another try.
      expect(await saved.current(refused: web.afterRenewal), isNull);
      expect(web.opened, hasLength(1));
    });

    test('gives up for a while if it can\'t be renewed', () async {
      start(cookie: login(-day));
      expect(await saved.current(), isNull);
      expect(await saved.current(), isNull);
      expect(web.opened, hasLength(1));
      // Signing in again fixes it right away.
      final fresh = login(day);
      saved.set(fresh);
      expect(await saved.current(), fresh);
    });

    test('isn\'t kept if the user signed out in the meantime', () async {
      start(cookie: login(-day), afterRenewal: login(day));
      web.loading = Completer();
      final waiting = saved.current();
      await pumpEventQueue();
      app.read(steamIdProvider.notifier).set('');
      saved.set('');
      web.loading!.complete();
      expect(await waiting, isNull);
      expect(app.read(steamLoginCookieProvider), isEmpty);
    });
  });
}
