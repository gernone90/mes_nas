import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/store.dart';
import '../services/nas_status.dart';
import 'admin_screen.dart';
import 'nas_settings_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Onglet Réglages : NAS, apparence, sécurité, à propos.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Réglages')),
      body: ListenableBuilder(
        listenable: Listenable.merge([Store.instance, NasStatus.instance]),
        builder: (context, _) {
          final store = Store.instance;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              const SectionTitle('Mes NAS'),
              for (final n in nasDefs) ...[
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(children: [
                    ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                      leading: Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          gradient: AppTheme.nasGradient(n.id),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(n.icon, color: Colors.white),
                      ),
                      title: Text(n.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(store.isConfigured(n.id)
                          ? store.host(n.id)!
                          : 'Non configuré'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => NasSettingsScreen(nasId: n.id))),
                    ),
                    if (store.isConfigured(n.id))
                      ListTile(
                        contentPadding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
                        leading: const SizedBox(
                            width: 46, child: Icon(Icons.admin_panel_settings_rounded)),
                        title: const Text('Interface d\'administration'),
                        subtitle: Text(store.adminUrl(n.id),
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => AdminScreen(nasId: n.id))),
                      ),
                  ]),
                ),
                const SizedBox(height: 12),
              ],
              const SectionTitle('Apparence'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Thème', style: tt.titleSmall),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<ThemeMode>(
                          segments: const [
                            ButtonSegment(
                                value: ThemeMode.system,
                                icon: Icon(Icons.brightness_auto_rounded),
                                label: Text('Auto')),
                            ButtonSegment(
                                value: ThemeMode.light,
                                icon: Icon(Icons.light_mode_rounded),
                                label: Text('Clair')),
                            ButtonSegment(
                                value: ThemeMode.dark,
                                icon: Icon(Icons.dark_mode_rounded),
                                label: Text('Sombre')),
                          ],
                          selected: {store.themeMode},
                          onSelectionChanged: (s) => store.setThemeMode(s.first),
                        ),
                      ),
                      const SizedBox(height: 16),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Afficher les fichiers en grille'),
                        subtitle: const Text('Avec aperçu des photos (téléchargé en Wi-Fi seulement)'),
                        value: store.gridView,
                        onChanged: store.setGridView,
                      ),
                    ],
                  ),
                ),
              ),
              const SectionTitle('Sécurité'),
              Card(
                child: Column(children: [
                  ListTile(
                    leading: const Icon(Icons.fingerprint_rounded),
                    title: const Text('Verrouillage de l\'appli'),
                    subtitle: Text(Platform.isIOS
                        ? 'Face ID, avec le code de l\'iPhone en secours. Reverrouillage après 5 min.'
                        : 'Empreinte, avec le code du téléphone en secours. Reverrouillage après 5 min.'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.lock_rounded),
                    title: const Text('Identifiants chiffrés'),
                    subtitle: Text(
                        '${Platform.isIOS ? 'Trousseau iOS' : 'Keystore Android'}, exclus des sauvegardes.'),
                  ),
                  const ListTile(
                    leading: Icon(Icons.vpn_lock_rounded),
                    title: Text('Accès à distance'),
                    subtitle: Text('Par Tailscale uniquement (aucun port ouvert sur la box).'),
                  ),
                ]),
              ),
              const SectionTitle('À propos'),
              Card(
                child: ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset('assets/logo.png', width: 40, height: 40),
                  ),
                  title: const Text('Mes NAS', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Version 1.2 · SMB 2/3 · usage personnel'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
