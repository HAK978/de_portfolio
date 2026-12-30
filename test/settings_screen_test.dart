// Settings shows the saved API keys, which take a moment to load after the
// app opens. Until then the fields used to look empty, and tapping Save under
// Storage Service erased the saved key.

import 'dart:async';
import 'dart:io';

import 'package:de_portfolio/screens/settings/settings_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, String> saved;
  late Completer<void> loading;
  late Directory files;

  setUp(() {
    saved = {'csfloat_api_key': 'my-csfloat-key', 'storage_api_key': 'my-storage-key'};
    loading = Completer();
    files = Directory.systemTemp.createTempSync('settings_test');
    addTearDown(() {
      try {
        files.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows can still be holding a file; it's in the temp folder anyway.
      }
    });
    binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => files.path)
      ..setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (call) async {
        final arguments = call.arguments as Map;
        final key = arguments['key'] as String?;
        switch (call.method) {
          case 'read':
            final value = saved[key];
            await loading.future;
            return value;
          case 'write':
            saved[key!] = arguments['value'] as String;
          case 'delete':
            saved.remove(key);
        }
        return null;
      });
  });

  Future<void> open(WidgetTester tester) async {
    // Wide, because the letters of the test font are.
    tester.view.physicalSize = const Size(1800, 6000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: SettingsScreen())));
  }

  /// Lets saved values load, including files, which need real time.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Finder field(String label) => find.widgetWithText(TextField, label);
  String textIn(WidgetTester tester, String label) => tester.widget<TextField>(field(label)).controller!.text;
  const csfloat = 'API Key';
  const url = 'Service URL';
  const storageKey = 'API Key (leave blank for local dev)';

  testWidgets('shows the saved keys once they have loaded', (tester) async {
    await open(tester);
    await tester.pump();
    expect(textIn(tester, storageKey), isEmpty);

    loading.complete();
    await settle(tester);
    expect(textIn(tester, csfloat), 'my-csfloat-key');
    expect(textIn(tester, storageKey), 'my-storage-key');
    expect(textIn(tester, url), 'https://harshcs2.duckdns.org');
  });

  testWidgets('saving before the keys have loaded does not erase them', (tester) async {
    await open(tester);
    await tester.tap(find.text('Save'));
    await tester.tap(find.text('Save Key'));
    await tester.pump();
    loading.complete();
    await settle(tester);
    expect(saved, {'csfloat_api_key': 'my-csfloat-key', 'storage_api_key': 'my-storage-key'});
  });

  testWidgets('saving does not replace your own server URL with the default', (tester) async {
    File('${files.path}/storage_service_url.txt').writeAsStringSync('https://my-server.example');
    await open(tester);
    await tester.tap(find.text('Save'));
    loading.complete();
    await settle(tester);
    expect(textIn(tester, url), 'https://my-server.example');
    expect(File('${files.path}/storage_service_url.txt').readAsStringSync(), 'https://my-server.example');
  });

  testWidgets('what you type while the keys load is kept', (tester) async {
    await open(tester);
    await tester.enterText(field(csfloat), 'new-key');
    loading.complete();
    await settle(tester);
    await tester.tap(find.text('Save Key'));
    await settle(tester);
    expect(saved['csfloat_api_key'], 'new-key');
  });

  testWidgets('clearing the CSFloat key and saving removes it', (tester) async {
    await open(tester);
    loading.complete();
    await settle(tester);
    await tester.enterText(field(csfloat), '');
    await tester.tap(find.text('Save Key'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('CSFloat API key removed'), findsOneWidget);
    await settle(tester);
    expect(saved.keys, ['storage_api_key']);
  });

  testWidgets('scrolls clear of the phone\'s navigation bar', (tester) async {
    tester.view
      ..physicalSize = const Size(1200, 700)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: SettingsScreen())));
    await tester.drag(find.byType(ListView), const Offset(0, -5000));
    await settle(tester);
    final last = tester.getRect(find.byType(Card).last);
    expect(last.bottom, lessThanOrEqualTo(700 - 48));
    expect(last.bottom, greaterThan(700 - 48 - 60), reason: 'really scrolled to the end');
  });
}
