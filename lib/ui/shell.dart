import 'package:material_ui/material_ui.dart';

import '../services/transfers.dart';
import 'favorites_screen.dart';
import 'home_screen.dart';
import 'settings_screen.dart';
import 'transfers_screen.dart';

/// Structure principale : barre de navigation en bas (accessible au pouce).
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [
          HomeScreen(),
          FavoritesScreen(),
          TransfersScreen(),
          SettingsScreen(),
        ],
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: Transfers.instance,
        builder: (context, _) {
          final n = Transfers.instance.activeCount;
          return NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Accueil',
              ),
              const NavigationDestination(
                icon: Icon(Icons.star_outline_rounded),
                selectedIcon: Icon(Icons.star_rounded),
                label: 'Favoris',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: n > 0,
                  label: Text('$n'),
                  child: const Icon(Icons.swap_vert_rounded),
                ),
                label: 'Transferts',
              ),
              const NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings_rounded),
                label: 'Réglages',
              ),
            ],
          );
        },
      ),
    );
  }
}
