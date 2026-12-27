import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/format.dart';
import '../core/store.dart';
import '../services/app_cache.dart';
import '../services/nas_status.dart';
import '../services/updates.dart';
import 'admin_screen.dart';
import 'home_screen.dart' show openNasAdmin;
import 'common.dart';
import 'nas_settings_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Onglet Réglages : NAS, apparence, fichiers, sécurité, mises à jour, à propos.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int? _cacheSize;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _refreshCache();
  }

  Future<void> _refreshCache() async {
    final s = await AppCache.size();
    if (mounted) setState(() => _cacheSize = s);
  }

  Future<void> _clearCache() async {
    await AppCache.clear();
    await _refreshCache();
    if (mounted) showMessage(context, 'Cache vidé.');
  }

  Future<void> _checkUpdate() async {
    setState(() => _checking = true);
    try {
      final u = await fetchLatestRelease();
      if (!mounted) return;
      if (u == null || !u.isNewer) {
        showMessage(context, 'Vous avez la dernière version ($appVersion).');
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.system_update_rounded),
          title: Text('Version ${u.version.replaceFirst('v', '')} disponible'),
          content: SingleChildScrollView(
            child: Text([
              if (u.notes.trim().isNotEmpty) u.notes.trim(),
              Platform.isIOS
                  ? 'Sur iPhone : lancez une compilation dans Codemagic, puis installez '
                      'la nouvelle IPA avec Sideloadly (vos réglages sont conservés).'
                  : 'Téléchargez l\'APK puis ouvrez-le : il s\'installe par-dessus la version '
                      'actuelle, en gardant vos réglages.',
            ].join('\n\n')),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Plus tard')),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                NasSmb.instance.openUrl(
                    !Platform.isIOS && u.apkUrl != null ? u.apkUrl! : u.pageUrl);
              },
              icon: Icon(Platform.isIOS ? Icons.open_in_new_rounded : Icons.download_rounded),
              label: Text(Platform.isIOS ? 'Voir' : 'Télécharger'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) showMessage(context, 'Impossible de vérifier (pas d\'accès à Internet ?).');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<T?> _choose<T>(String title, List<(T, String)> options, T current) =>
      showModalBottomSheet<T>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
            ),
            for (final (v, label) in options)
              ListTile(
                leading: Icon(v == current
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded),
                title: Text(label),
                onTap: () => Navigator.pop(ctx, v),
              ),
            const SizedBox(height: 8),
          ]),
        ),
      );

  static const _thumbLabels = ['Wi-Fi seulement', 'Toujours (même en 4G/5G)', 'Jamais'];
  static String _relockLabel(int m) => m == 0 ? 'Immédiatement' : 'Après $m min';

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
              // ------------------------------------------------ NAS
              SectionTitle('Mes NAS',
                  trailing: nasDefs.length > 1
                      ? TextButton.icon(
                          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) => const ReorderNasScreen())),
                          icon: const Icon(Icons.swap_vert_rounded, size: 18),
                          label: const Text('Réorganiser'),
                        )
                      : null),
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
                      subtitle: Text('${n.brandLabel} · '
                          '${store.isConfigured(n.id) ? store.host(n.id)! : 'non configuré'}'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => NasSettingsScreen(nasId: n.id))),
                    ),
                    if (store.isConfigured(n.id) &&
                        (n.brand != NasBrand.other || store.adminUrl(n.id).isNotEmpty))
                      ListTile(
                        contentPadding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
                        leading: const SizedBox(
                            width: 46, child: Icon(Icons.admin_panel_settings_rounded)),
                        title: const Text('Administration'),
                        subtitle: Text(store.adminUrl(n.id),
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => n.brand == NasBrand.other
                            ? openNasAdmin(context, n.id)
                            : Navigator.of(context).push(MaterialPageRoute<void>(
                                builder: (_) => AdminScreen(nasId: n.id))),
                      ),
                  ]),
                ),
                const SizedBox(height: 12),
              ],
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const NasSettingsScreen(nasId: null))),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Ajouter un NAS'),
              ),

              // ------------------------------------------------ Apparence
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
                      const SizedBox(height: 18),
                      Text('Couleur', style: tt.titleSmall),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (var i = 0; i < AppTheme.accents.length; i++)
                            Tooltip(
                              message: AppTheme.accents[i].$1,
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () => store.setAccent(i),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    gradient: AppTheme.brandOf(i),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      width: 3,
                                      color: store.accent == i
                                          ? Theme.of(context).colorScheme.onSurface
                                          : Colors.transparent,
                                    ),
                                  ),
                                  child: store.accent == i
                                      ? const Icon(Icons.check_rounded, color: Colors.white)
                                      : null,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Accès rapide sur l\'accueil'),
                        subtitle: const Text('Vos favoris sous les cartes des NAS'),
                        value: store.showQuickAccess,
                        onChanged: store.setShowQuickAccess,
                      ),
                    ],
                  ),
                ),
              ),

              // ------------------------------------------------ Fichiers
              const SectionTitle('Fichiers'),
              Card(
                child: Column(children: [
                  SwitchListTile(
                    secondary: const Icon(Icons.grid_view_rounded),
                    title: const Text('Affichage en grille'),
                    subtitle: const Text('Avec aperçu des photos'),
                    value: store.gridView,
                    onChanged: store.setGridView,
                  ),
                  ListTile(
                    leading: const Icon(Icons.image_rounded),
                    title: const Text('Télécharger les miniatures'),
                    subtitle: Text(_thumbLabels[store.thumbMode.clamp(0, 2)]),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () async {
                      final v = await _choose<int>(
                          'Miniatures des photos',
                          [for (var i = 0; i < 3; i++) (i, _thumbLabels[i])],
                          store.thumbMode);
                      if (v != null) store.setThumbMode(v);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.sort_rounded),
                    title: const Text('Tri par défaut'),
                    subtitle: Text('${switch (store.sortField) {
                      SortField.name => 'Nom',
                      SortField.date => 'Date',
                      SortField.size => 'Taille',
                    }} ${store.sortAscending ? '↑' : '↓'}'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () async {
                      final v = await _choose<String>(
                          'Trier les fichiers par',
                          const [
                            ('name:asc', 'Nom (A → Z)'),
                            ('name:desc', 'Nom (Z → A)'),
                            ('date:desc', 'Date (plus récents d\'abord)'),
                            ('date:asc', 'Date (plus anciens d\'abord)'),
                            ('size:desc', 'Taille (plus gros d\'abord)'),
                            ('size:asc', 'Taille (plus petits d\'abord)'),
                          ],
                          '${store.sortField.name}:${store.sortAscending ? 'asc' : 'desc'}');
                      if (v != null) {
                        store.setSort(SortField.values.byName(v.split(':')[0]), v.endsWith('asc'));
                      }
                    },
                  ),
                  SwitchListTile(
                    secondary: const Icon(Icons.visibility_rounded),
                    title: const Text('Afficher les fichiers cachés'),
                    subtitle: const Text('Fichiers « . », @eaDir, #recycle (corbeille)…'),
                    value: store.showHidden,
                    onChanged: store.setShowHidden,
                  ),
                  ListTile(
                    leading: const Icon(Icons.cleaning_services_rounded),
                    title: const Text('Vider le cache'),
                    subtitle: Text(_cacheSize == null
                        ? 'Calcul…'
                        : 'Aperçus et miniatures : ${formatSize(_cacheSize!)}'),
                    onTap: _clearCache,
                  ),
                ]),
              ),

              // ------------------------------------------------ Sécurité
              const SectionTitle('Sécurité'),
              Card(
                child: Column(children: [
                  ListTile(
                    leading: const Icon(Icons.fingerprint_rounded),
                    title: const Text('Reverrouiller l\'appli'),
                    subtitle: Text('${_relockLabel(store.relockMinutes)} en arrière-plan · '
                        '${Platform.isIOS ? 'Face ID' : 'empreinte'} ou code du téléphone'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () async {
                      final v = await _choose<int>(
                          'Reverrouiller l\'appli',
                          [for (final m in const [0, 1, 5, 15, 30]) (m, _relockLabel(m))],
                          store.relockMinutes);
                      if (v != null) store.setRelockMinutes(v);
                    },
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
                  ListTile(
                    leading: const Icon(Icons.vpn_key_rounded),
                    title: const Text('Ouvrir Tailscale'),
                    trailing: const Icon(Icons.open_in_new_rounded),
                    onTap: () => NasSmb.instance.openTailscale(),
                  ),
                ]),
              ),

              // ------------------------------------------------ À propos
              const SectionTitle('À propos'),
              Card(
                child: Column(children: [
                  ListTile(
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.asset('assets/logo.png', width: 40, height: 40),
                    ),
                    title: const Text('Mes NAS', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('Version $appVersion · SMB 2/3 · usage personnel'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.system_update_rounded),
                    title: const Text('Rechercher une mise à jour'),
                    trailing: _checking
                        ? const SizedBox(
                            width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.chevron_right_rounded),
                    onTap: _checking ? null : _checkUpdate,
                  ),
                ]),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Changer l'ordre des NAS (glisser-déposer).
class ReorderNasScreen extends StatelessWidget {
  const ReorderNasScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ordre des NAS')),
      body: ListenableBuilder(
        listenable: Store.instance,
        builder: (context, _) {
          final l = nasDefs;
          return ReorderableListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: l.length,
            onReorderItem: (a, b) => Store.instance.reorderNas(a, b),
            itemBuilder: (context, i) {
              final n = l[i];
              return Card(
                key: ValueKey(n.id),
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      gradient: AppTheme.nasGradient(n.id),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(n.icon, color: Colors.white),
                  ),
                  title: Text(n.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(n.brandLabel),
                  trailing: ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_handle_rounded),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
