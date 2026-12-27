import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/errors.dart';
import '../core/store.dart';
import '../services/app_lock.dart';
import '../services/nas_status.dart';
import '../services/shared_inbox.dart';
import 'admin_screen.dart';
import 'browser_screen.dart';
import 'common.dart';
import 'favorites_screen.dart';
import 'nas_settings_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Ouvre l'interface d'administration (DSM / QTS) du NAS.
Future<void> openNasAdmin(BuildContext context, String nasId) async {
  final url = Store.instance.adminUrl(nasId);
  final host = Uri.tryParse(url)?.host ?? '';
  try {
    await NasSmb.instance.openAdmin(
      url: url,
      allowedHost: host,
      title: '${nasDef(nasId).adminName} · ${nasDef(nasId).label}',
    );
  } catch (e) {
    if (context.mounted) {
      showMessage(context, 'Impossible d\'ouvrir l\'administration : ${errorMessage(e)}');
    }
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 6 || h >= 18) return 'Bonsoir';
    if (h < 13) return 'Bonjour';
    return 'Bon après-midi';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(
          [NasStatus.instance, Store.instance, SharedInbox.instance, AppLock.instance]),
      builder: (context, _) {
        final status = NasStatus.instance;
        final inbox = SharedInbox.instance;
        final configured = nasDefs.where((n) => Store.instance.isConfigured(n.id)).length;
        final online = nasDefs.where((n) => status.stateOf(n.id) == NasState.online).length;
        final favs = Store.instance.favorites.take(6).toList();

        return RefreshIndicator(
          onRefresh: status.checkAll,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: _Header(
                  greeting: _greeting(),
                  subtitle: configured == 0
                      ? 'Configurez votre premier NAS pour commencer'
                      : '$online NAS sur $configured en ligne',
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                sliver: SliverList.list(children: [
                  if (AppLock.instance.noDeviceLock)
                    const _InfoBanner(
                      icon: Icons.warning_amber_rounded,
                      text: 'Aucun verrouillage (code, empreinte, Face ID) n\'est configuré sur '
                          'ce téléphone : l\'appli ne peut pas être protégée.',
                    ),
                  if (inbox.pending.isNotEmpty) _SharedBanner(count: inbox.pending.length),
                  if (status.noneReachable) const _TailscaleCard(),
                  const SectionTitle('Mes NAS'),
                  for (final n in nasDefs) ...[
                    _NasCard(def: n, state: status.stateOf(n.id)),
                    const SizedBox(height: 14),
                  ],
                  const _AddNasCard(),
                  if (favs.isNotEmpty && Store.instance.showQuickAccess) ...[
                    const SectionTitle('Accès rapide'),
                    SizedBox(
                      height: 108,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: favs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (context, i) => _FavChip(fav: favs[i]),
                      ),
                    ),
                  ],
                ]),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.greeting, required this.subtitle});
  final String greeting;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: AppTheme.brandOf(Store.instance.accent),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
      ),
      margin: const EdgeInsets.only(bottom: 8),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 26),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$greeting 👋',
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            color: Colors.white, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(subtitle, style: const TextStyle(color: Colors.white70, fontSize: 15)),
                  ],
                ),
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.asset('assets/logo.png', width: 52, height: 52),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NasCard extends StatelessWidget {
  const _NasCard({required this.def, required this.state});
  final NasDef def;
  final NasState state;

  void _openFiles(BuildContext context) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BrowserScreen(
          nasId: def.id,
          share: null,
          path: '',
          pickMode: SharedInbox.instance.pending.isNotEmpty),
    ));
  }

  void _openSettings(BuildContext context) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => NasSettingsScreen(nasId: def.id)));

  @override
  Widget build(BuildContext context) {
    final configured = state != NasState.notConfigured;
    final host = Store.instance.host(def.id) ?? '';
    final ms = NasStatus.instance.latencyOf(def.id);
    final accent = AppTheme.nasGradient(def.id).colors.first;
    final (label, color) = switch (state) {
      NasState.online => ('En ligne', const Color(0xFF4ADE80)),
      NasState.offline => ('Hors ligne', const Color(0xFFFF6B6B)),
      NasState.checking => ('Vérification…', Colors.white70),
      NasState.notConfigured => ('À configurer', Colors.white70),
    };

    return Container(
      decoration: BoxDecoration(
        gradient: AppTheme.nasGradient(def.id),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(color: accent.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 8)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => configured ? _openFiles(context) : _openSettings(context),
          child: Stack(
            children: [
              // Grand pictogramme décoratif en filigrane.
              Positioned(
                right: -24,
                bottom: -30,
                child: Icon(def.icon, size: 170, color: Colors.white.withValues(alpha: 0.10)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 12, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Icon(def.icon, color: Colors.white, size: 28),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(def.label,
                                  style: const TextStyle(
                                      color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                              Row(children: [
                                PulseDot(color: color, pulse: state == NasState.online, size: 8),
                                Text(label,
                                    style: const TextStyle(
                                        color: Colors.white, fontWeight: FontWeight.w600)),
                              ]),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Réglages ${def.label}',
                          onPressed: () => _openSettings(context),
                          icon: const Icon(Icons.tune_rounded, color: Colors.white),
                        ),
                      ],
                    ),
                    if (configured) ...[
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        _Pill(
                          icon: NasStatus.routeOf(host) == 'Tailscale'
                              ? Icons.vpn_lock_rounded
                              : Icons.wifi_rounded,
                          text: NasStatus.routeOf(host),
                        ),
                        if (ms != null) _Pill(icon: Icons.speed_rounded, text: '$ms ms'),
                        _Pill(icon: Icons.lan_rounded, text: host),
                      ]),
                    ],
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Row(
                        children: configured
                            ? [
                                Expanded(
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: accent,
                                    ),
                                    onPressed: () => _openFiles(context),
                                    icon: const Icon(Icons.folder_open_rounded),
                                    label: const Text('Fichiers'),
                                  ),
                                ),
                                if (def.brand != NasBrand.other ||
                                    Store.instance.adminUrl(def.id).isNotEmpty) ...[
                                const SizedBox(width: 10),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: const BorderSide(color: Colors.white70),
                                    ),
                                    // Synology / QNAP : tableau de bord mobile ;
                                    // autre marque : interface web directement.
                                    onPressed: () => def.brand == NasBrand.other
                                        ? openNasAdmin(context, def.id)
                                        : Navigator.of(context).push(MaterialPageRoute<void>(
                                            builder: (_) => AdminScreen(nasId: def.id))),
                                    icon: const Icon(Icons.admin_panel_settings_rounded),
                                    label: const Text('Admin'),
                                  ),
                                ),
                                ],
                              ]
                            : [
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: accent,
                                  ),
                                  onPressed: () => _openSettings(context),
                                  icon: const Icon(Icons.add_link_rounded),
                                  label: const Text('Configurer'),
                                ),
                              ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Carte « Ajouter un NAS » (bordure pointillée façon emplacement libre).
class _AddNasCard extends StatelessWidget {
  const _AddNasCard();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const NasSettingsScreen(nasId: null))),
        child: Container(
          height: 84,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: cs.outlineVariant, width: 2),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.add_circle_outline_rounded, color: cs.primary),
            const SizedBox(width: 10),
            Text('Ajouter un NAS',
                style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700, fontSize: 16)),
          ]),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
        ]),
      );
}

class _FavChip extends StatelessWidget {
  const _FavChip({required this.fav});
  final Favorite fav;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 150,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => FavoritesScreen.openFavorite(context, fav),

          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TypeIcon(name: fav.name, isDir: fav.isDir, size: 38),
                const Spacer(),
                Text(fav.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(nasDef(fav.nasId).label, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TailscaleCard extends StatelessWidget {
  const _TailscaleCard();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        color: cs.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.cloud_off_rounded, color: cs.onErrorContainer),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Aucun NAS ne répond',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: cs.onErrorContainer, fontWeight: FontWeight.w700)),
                ),
              ]),
              const SizedBox(height: 8),
              Text(
                'Vérifiez que Tailscale est connecté sur ce téléphone '
                '(et que les NAS sont allumés).',
                style: TextStyle(color: cs.onErrorContainer),
              ),
              const SizedBox(height: 14),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: () async {
                    final opened = await NasSmb.instance.openTailscale();
                    if (!opened && context.mounted) {
                      showMessage(
                          context,
                          Platform.isIOS
                              ? 'Ouvrez l\'appli Tailscale et activez la connexion.'
                              : 'Tailscale n\'est pas installé : installez-le depuis le Play Store.');
                    }
                  },
                  icon: const Icon(Icons.vpn_lock_rounded),
                  label: const Text('Ouvrir Tailscale'),
                ),
                OutlinedButton.icon(
                  onPressed: NasStatus.instance.checkAll,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Réessayer'),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class _SharedBanner extends StatelessWidget {
  const _SharedBanner({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        color: cs.tertiaryContainer,
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
          leading: Icon(Icons.ios_share_rounded, color: cs.onTertiaryContainer),
          title: Text(
            count == 1 ? '1 fichier reçu à envoyer' : '$count fichiers reçus à envoyer',
            style: TextStyle(color: cs.onTertiaryContainer, fontWeight: FontWeight.w700),
          ),
          subtitle: Text('Touchez un NAS puis choisissez le dossier.',
              style: TextStyle(color: cs.onTertiaryContainer)),
          trailing: TextButton(
            onPressed: SharedInbox.instance.discard,
            child: const Text('Abandonner'),
          ),
        ),
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Card(child: ListTile(leading: Icon(icon), title: Text(text))),
      );
}
