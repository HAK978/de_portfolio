import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/preferences.dart';

/// The saved choices. main() replaces this with the ones loaded from disk.
final preferencesProvider = Provider<Preferences>((ref) => Preferences());

/// Whether your totals show as "$••••", e.g. for a screenshot.
final hideAmountsProvider =
    NotifierProvider<HideAmountsNotifier, bool>(HideAmountsNotifier.new);

class HideAmountsNotifier extends Notifier<bool> {
  static const _key = 'hideAmounts';

  @override
  bool build() => ref.watch(preferencesProvider).readBool(_key, or: false);

  void toggle() {
    state = !state;
    ref.read(preferencesProvider).write(_key, state);
  }
}

/// Whether the Inventory tab leaves out coins, medals and other items you
/// can't sell.
final hideUnsellableProvider =
    NotifierProvider<HideUnsellableNotifier, bool>(HideUnsellableNotifier.new);

class HideUnsellableNotifier extends Notifier<bool> {
  static const _key = 'hideUnsellable';

  @override
  bool build() => ref.watch(preferencesProvider).readBool(_key, or: false);

  void set(bool value) {
    state = value;
    ref.read(preferencesProvider).write(_key, value);
  }
}
