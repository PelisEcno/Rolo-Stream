import 'package:flutter/material.dart';
import 'package:rolostream_core/rolostream_core.dart';
import '../../services/source_registry.dart';
import '../theme/app_theme.dart';
import '../widgets/frosted_panel.dart';
import 'airing_screen.dart';
import 'explore_screen.dart';
import 'favorites_screen.dart';
import 'home_screen.dart';

import 'settings_screen.dart';
import '../widgets/update_dialog.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // Al entrar se busca una versión nueva en GitHub (como mucho cada 6 h).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkForUpdates(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Scaffold(
      // Al cambiar de fuente se recrean las pantallas que dependen de ella
      // (la clave incluye el id), así recargan desde la nueva fuente.
      body: Row(
        children: [
          if (wide) ...[
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: FrostedPanel(
                  borderRadius: BorderRadius.circular(20),
                  child: NavigationRail(
                    minWidth: 78,
                    backgroundColor: Colors.transparent,
                    indicatorColor: const Color(0x33F47521),
                    selectedIconTheme:
                        const IconThemeData(color: AppColors.primary),
                    unselectedIconTheme:
                        const IconThemeData(color: AppColors.textMuted),
                    selectedLabelTextStyle: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700),
                    unselectedLabelTextStyle: const TextStyle(
                        color: AppColors.textMuted,
                        fontWeight: FontWeight.w500),
                    labelType: NavigationRailLabelType.all,
                    groupAlignment: -0.85,
                    selectedIndex: _index,
                    onDestinationSelected: (i) => setState(() => _index = i),
                    leading: const Padding(
                      padding: EdgeInsets.only(top: 16, bottom: 24),
                      child: Icon(Icons.play_circle_fill_rounded,
                          color: AppColors.primary, size: 30),
                    ),
                    destinations: const [
                      NavigationRailDestination(
                          icon: Icon(Icons.home_outlined),
                          label: Text('Inicio')),
                      NavigationRailDestination(
                          icon: Icon(Icons.live_tv_outlined),
                          label: Text('Emisión')),
                      NavigationRailDestination(
                          icon: Icon(Icons.explore_outlined),
                          label: Text('Explorar')),
                      NavigationRailDestination(
                          icon: Icon(Icons.bookmark_border_rounded),
                          label: Text('Mi lista')),
                      NavigationRailDestination(
                          icon: Icon(Icons.person_outline_rounded),
                          label: Text('Cuenta')),
                    ],
                  ),
                ),
              ),
            ),
          ],
          Expanded(
            child: StreamBuilder<SourcePlugin>(
              stream: pluginRegistry.changes,
              initialData: pluginRegistry.active,
              builder: (context, snap) {
                final id = snap.data!.id;
                return IndexedStack(
                  index: _index,
                  children: [
                    HomeScreen(key: ValueKey('home-$id')),
                    AiringScreen(key: ValueKey('airing-$id')),
                    ExploreScreen(key: ValueKey('explore-$id')),
                    const FavoritesScreen(),
                    const SettingsScreen(),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: wide
          ? null
          : DecoratedBox(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.divider)),
              ),
              child: NavigationBar(
                selectedIndex: _index,
                onDestinationSelected: (i) => setState(() => _index = i),
                destinations: const [
                  NavigationDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home_filled),
                      label: 'Inicio'),
                  NavigationDestination(
                      icon: Icon(Icons.live_tv_outlined),
                      selectedIcon: Icon(Icons.live_tv_rounded),
                      label: 'Emisión'),
                  NavigationDestination(
                      icon: Icon(Icons.explore_outlined),
                      selectedIcon: Icon(Icons.explore),
                      label: 'Explorar'),
                  NavigationDestination(
                      icon: Icon(Icons.bookmark_border_rounded),
                      selectedIcon: Icon(Icons.bookmark_rounded),
                      label: 'Mi lista'),
                  NavigationDestination(
                      icon: Icon(Icons.person_outline_rounded),
                      selectedIcon: Icon(Icons.person_rounded),
                      label: 'Cuenta'),
                ],
              ),
            ),
    );
  }
}
