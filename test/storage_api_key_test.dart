// The storage server's API key is saved in secure storage, which takes a
// moment to read after the app opens. Requests have to wait for it: without
// the key the server answers "wrong API key", which the app then showed.

import 'dart:convert';
import 'dart:io';

import 'package:de_portfolio/providers/storage_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('the first status check waits for the saved API key', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => Directory.systemTemp.path,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return call.method == 'read' ? 'saved-key' : null;
      },
    );
    final keysSent = <String?>[];
    final server = MockClient((request) async {
      final key = request.headers['X-Api-Key'];
      keysSent.add(key);
      return key == 'saved-key'
          ? http.Response(jsonEncode({'ready': true}), 200)
          : http.Response(jsonEncode({'error': 'Invalid or missing API key'}), 401);
    });

    await http.runWithClient(() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.listen(storageStatusProvider, (_, _) {});
      final status = await container.read(storageStatusProvider.future);
      expect(status.unauthorized, isFalse);
      expect(status.isReady, isTrue);
    }, () => server);
    expect(keysSent, ['saved-key']);
  });
}
