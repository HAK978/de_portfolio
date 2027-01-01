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
  Future<Object?> ask(String question, List<Object?> about, {bool signedIn = false}) async {
    final address = _questions.replace(queryParameters: {'q': question, 'qp': jsonEncode(about)});
    final cookie = signedIn ? await login?.call() : null;
    final headers = {
      'x-valve-request-type': 'queryAction',
      if (cookie != null) 'Cookie': 'steamLoginSecure=$cookie',
    };
    final response =
        await (_client?.get(address, headers: headers) ?? http.get(address, headers: headers)).timeout(requestTimeout);
    if (response.statusCode == 429) throw const SteamBusyException();
    if (response.statusCode != 200) {
      throw FormatException('Steam had a problem (${response.statusCode}). Try again later.');
    }
    final answer = jsonDecode(utf8.decode(response.bodyBytes));
    return answer is Map<String, dynamic> ? answer['data'] : null;
  }
}
