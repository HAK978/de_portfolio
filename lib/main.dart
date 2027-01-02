import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'app.dart';
import 'firebase_options.dart';
import 'providers/portfolio_history_provider.dart';
import 'providers/preferences_provider.dart';
import 'providers/purchases_provider.dart';
import 'providers/server_prices_provider.dart';
import 'services/preferences.dart';
import 'theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Initialize Firebase — wrapped in try/catch so the app works
  // even if Firebase isn't configured yet. Once you run
  // `flutterfire configure`, this will connect to your project.
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    debugPrint('Firebase initialized');
    // Activate App Check before any callable function or Firestore
    // request fires. Play Integrity attests that this is a real
    // install of our app; createCustomToken (and any future
    // enforceAppCheck-flagged endpoints) reject calls without a
    // valid attestation token.
    //
    // In debug builds we use the Debug provider so emulator runs
    // still work — register the printed debug token in the Firebase
    // Console > App Check > Apps > Manage debug tokens.
    try {
      await FirebaseAppCheck.instance.activate(
        providerAndroid: kDebugMode
            ? const AndroidDebugProvider()
            : const AndroidPlayIntegrityProvider(),
        providerApple: kDebugMode
            ? const AppleDebugProvider()
            : const AppleDeviceCheckProvider(),
      );
      debugPrint('App Check activated');
    } catch (e) {
      debugPrint('App Check activation failed: $e');
    }
  } catch (e) {
    debugPrint('Firebase not configured yet, running in offline mode: $e');
  }

  final (preferences, _) = await (Preferences.load(), AppTheme.loadFont()).wait;

  runApp(
    // ProviderScope is required at the root of every Riverpod app.
    // It stores the state of all providers. Think of it as the
    // "container" that holds your entire app state tree.
    ProviderScope(
      overrides: [preferencesProvider.overrideWithValue(preferences)],
      child: const DePortfolioApp(),
    ),
  );
}

class DePortfolioApp extends ConsumerStatefulWidget {
  const DePortfolioApp({super.key});

  @override
  ConsumerState<DePortfolioApp> createState() => _DePortfolioAppState();
}

class _DePortfolioAppState extends ConsumerState<DePortfolioApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // App is foreground at startup — engage wakelock immediately so
    // the very first session matches the "screen stays on while
    // app is open" expectation.
    WakelockPlus.enable();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Foreground-aware: keep the screen on while you're actively
    // using the app, release the wakelock the moment you task-switch
    // or lock the phone so the OS can sleep normally. Avoids the
    // "always on whether you're using it or not" battery drain of
    // the original startup-only Enable() call.
    switch (state) {
      case AppLifecycleState.resumed:
        WakelockPlus.enable();
        // The server may have refreshed its prices since you left.
        ref.read(serverPricesProvider.notifier).refresh();
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        WakelockPlus.disable();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(portfolioRecorderProvider); // saves each day's total
    ref.listen(historyBackupProvider, (_, _) {}); // and backs them up
    ref.listen(paidPricesRestoreProvider, (_, _) {});
    ref.listen(purchaseUpdaterProvider, (_, _) {});

    return MaterialApp.router(
      title: 'de_portfolio',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      routerConfig: goRouter,
    );
  }
}
