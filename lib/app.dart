import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'models/cs2_item.dart';
import 'providers/inventory_provider.dart';
import 'providers/server_prices_provider.dart';
import 'providers/storage_provider.dart';
import 'screens/home/home_screen.dart';
import 'screens/inventory/inventory_screen.dart';
import 'screens/inventory/item_detail_screen.dart';
import 'screens/profit/profit_screen.dart';
import 'screens/search/search_screen.dart';
import 'screens/storage/storage_screen.dart';
import 'screens/settings/settings_screen.dart';

/// The bottom navigation bar around the four tabs.
///
/// Every tab stays alive in the background, so it keeps its scroll position,
/// open units and open item while you look at another one.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.tabs});

  final StatefulNavigationShell tabs;

  static const _home = 0;
  static const _storage = 2;

  void _open(int tab, WidgetRef ref) {
    final isOpen = tab == tabs.currentIndex;
    if (!isOpen && tab == _home) ref.read(serverPricesProvider.notifier).refresh();
    if (!isOpen && tab == _storage) ref.invalidate(storageStatusProvider);
    // Tapping the open tab goes back to its first page.
    tabs.goBranch(tab, initialLocation: isOpen);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: tabs,
      bottomNavigationBar: NavigationBar(
        selectedIndex: tabs.currentIndex,
        onDestinationSelected: (tab) => _open(tab, ref),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.inventory_2), label: 'Inventory'),
          NavigationDestination(icon: Icon(Icons.storage), label: 'Storage'),
          NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
        ],
      ),
    );
  }
}

/// An item opened from Home, wherever you keep it. Follows price updates.
class _OwnedItemScreen extends ConsumerWidget {
  const _OwnedItemScreen({required this.marketHashName});

  final String marketHashName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watch(ownedItemsProvider.select((items) =>
        items.where((item) => item.marketHashName == marketHashName).firstOrNull));
    return ItemDetailScreen(itemId: marketHashName, passedItem: item);
  }
}

Widget _passedItemScreen(BuildContext context, GoRouterState state) {
  final item = state.extra as CS2Item;
  return ItemDetailScreen(itemId: item.marketHashName, passedItem: item);
}

final goRouter = createRouter();

/// Each tab is a branch with its own stack of pages.
GoRouter createRouter() => GoRouter(
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, tabs) => AppShell(tabs: tabs),
      branches: [
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const HomeScreen(),
            routes: [
              GoRoute(
                path: 'item',
                builder: (context, state) =>
                    _OwnedItemScreen(marketHashName: state.extra as String),
              ),
              GoRoute(path: 'profit', builder: (context, state) => const ProfitScreen()),
            ],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/inventory',
            builder: (context, state) => const InventoryScreen(),
            routes: [
              GoRoute(
                path: ':itemId',
                builder: (context, state) =>
                    ItemDetailScreen(itemId: state.pathParameters['itemId']!),
              ),
            ],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/storage',
            builder: (context, state) => const StorageScreen(),
            routes: [GoRoute(path: 'item', builder: _passedItemScreen)],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/search',
            builder: (context, state) => const SearchScreen(),
            routes: [GoRoute(path: 'item', builder: _passedItemScreen)],
          ),
        ]),
      ],
    ),
    // Opened with the gear icon on every tab, on top of all of them.
    GoRoute(
      path: '/settings',
      builder: (context, state) => const SettingsScreen(),
    ),
  ],
);
