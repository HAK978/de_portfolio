import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Keeps totals, filtered lists and other computed values up to date while the
/// tab that shows them is hidden.
///
/// Riverpod pauses values nobody can see and catches up when they come back
/// into view, in the middle of drawing the frame. When one computed value
/// depends on another, that fails with "markNeedsBuild called during build".
/// Riverpod 3.5 fixes it, but needs a newer Flutter; until then, a value that's
/// never paused has nothing to catch up on.
final class KeepUpToDate extends ProviderObserver {
  @override
  void didAddProvider(ProviderObserverContext context, Object? value) {
    final provider = context.provider;
    if (provider is! Provider || provider.isAutoDispose) return;
    // Not right away: the provider is still being created.
    scheduleMicrotask(() {
      try {
        context.container.listen(provider, (_, _) {});
      } on StateError {
        // The app closed in the meantime.
      }
    });
  }
}
