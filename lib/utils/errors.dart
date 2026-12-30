import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show ClientException;

/// How long to wait for one answer before giving up on it.
const requestTimeout = Duration(seconds: 20);

/// Whether [error] means there was no answer at all.
bool isConnectionError(Object error) =>
    error is ClientException || error is SocketException || error is TimeoutException;

/// [error] in words for the screen. [service] is who didn't answer.
String describeError(Object error, {String service = 'Steam'}) {
  if (isConnectionError(error)) {
    return 'Could not reach $service. Check your connection and try again.';
  }
  if (error is FormatException) return error.message;
  return '$error'.replaceFirst('Exception: ', '');
}
