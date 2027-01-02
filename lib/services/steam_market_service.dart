import 'dart:convert';

import 'package:http/http.dart' as http;

import '../utils/errors.dart';
import 'steam_web_login.dart';

/// Steam turned a request down because there were too many.
class SteamBusyException implements Exception {
  const SteamBusyException();

  @override
  String toString() => 'Steam is limiting requests right now. Try again in a few minutes.';
}

/// Steam wants the user to sign in again.
class SteamSignInException implements Exception {
  const SteamSignInException();

  @override
  String toString() => 'Steam wants you to sign in again. Open Settings and tap "Re-sign in".';
}

/// Asks Steam's market what its own web page asks.
///
/// That needs no login, but then Steam allows only a few questions in a row. So
/// save the answers.
class SteamMarketService {
  SteamMarketService({this.login, this._client});

  final SteamLoginSource? login;
  final http.Client? _client;

  static final _questions = Uri.https('steamcommunity.com', '/market/actions');

  /// Steam's answer to [question], or null if it has none.
  ///
  /// With [signedIn] it uses the user's login if there is one. Prices then come
  /// in their wallet's currency instead of USD.
  Future<Object?> ask(String question, List<Object?> about, {bool signedIn = false}) async =>
      _answerIn(await _send(question, about, signedIn ? await login?.call() : null));

  /// Like [ask], for questions about the user's own account.
  Future<Object?> askAsUser(String question, List<Object?> about) async {
    String? refused;
    // Steam can turn a login down early, so try once more with a renewed one.
    for (var attempt = 0; attempt < 2; attempt++) {
      final cookie = await login?.call(refused: refused);
      if (cookie == null) break;
      final response = await _send(question, about, cookie);
      if (response.statusCode != 401 && response.statusCode != 403) return _answerIn(response);
      refused = cookie;
    }
    throw const SteamSignInException();
  }

  Future<http.Response> _send(String question, List<Object?> about, String? cookie) {
    final address = _questions.replace(queryParameters: {'q': question, 'qp': jsonEncode(about)});
    final headers = {
      'x-valve-request-type': 'queryAction',
      if (cookie != null) 'Cookie': 'steamLoginSecure=$cookie',
    };
    return (_client?.get(address, headers: headers) ?? http.get(address, headers: headers)).timeout(requestTimeout);
  }

  static Object? _answerIn(http.Response response) {
    if (response.statusCode == 429) throw const SteamBusyException();
    if (response.statusCode != 200) {
      throw FormatException('Steam had a problem (${response.statusCode}). Try again later.');
    }
    final answer = jsonDecode(utf8.decode(response.bodyBytes));
    return answer is Map<String, dynamic> ? answer['data'] : null;
  }
}
