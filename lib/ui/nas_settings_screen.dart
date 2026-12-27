import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/errors.dart';
import '../core/store.dart';
import '../services/admin_api.dart';
import '../services/nas_status.dart';
import 'theme.dart';

/// Ajout ([nasId] == null) ou modification d'un NAS.
class NasSettingsScreen extends StatefulWidget {
  const NasSettingsScreen({super.key, required this.nasId});
  final String? nasId;

  @override
  State<NasSettingsScreen> createState() => _NasSettingsScreenState();
}

class _NasSettingsScreenState extends State<NasSettingsScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _host = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _domain = TextEditingController();
  final _admin = TextEditingController();
  late String _id;
  late bool _isNew;
  NasBrand _brand = NasBrand.synology;
  int _icon = 0;
  int _color = 0;
  bool _obscure = true;
  bool _busy = false;
  String? _result;
  bool _resultOk = false;

  @override
  void initState() {
    super.initState();
    final store = Store.instance;
    _isNew = widget.nasId == null || !store.nasList.any((n) => n.id == widget.nasId);
    _id = widget.nasId ?? store.newNasId();
    if (_isNew) {
      _color = store.nasList.length % AppTheme.nasGradients.length;
    } else {
      final d = nasDef(_id);
      _name.text = d.label;
      _brand = d.brand;
      _icon = d.iconIndex;
      _color = d.colorIndex;
      _admin.text = store.hasCustomAdminUrl(_id) ? store.adminUrl(_id) : '';
      _load();
    }
  }

  Future<void> _load() async {
    final c = await NasSmb.instance.loadCredentials(_id).catchError((_) => null);
    if (!mounted || c == null) return;
    setState(() {
      _host.text = c.host;
      _user.text = c.username;
      _pass.text = c.password;
      _domain.text = c.domain;
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _host, _user, _pass, _domain, _admin]) {
      c.dispose();
    }
    super.dispose();
  }

  NasDef get _def => NasDef(
        id: _id,
        label: _name.text.trim().isEmpty ? _brandName(_brand) : _name.text.trim(),
        brand: _brand,
        iconIndex: _icon,
        colorIndex: _color,
      );

  static String _brandName(NasBrand b) => switch (b) {
        NasBrand.synology => 'Synology',
        NasBrand.qnap => 'QNAP',
        NasBrand.other => 'Mon NAS',
      };

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _result = null;
    });
    final store = Store.instance;
    final host = _host.text.trim();
    try {
      await store.saveNas(_def);
      _isNew = false;
      await NasSmb.instance.saveCredentials(
        _id,
        SmbCredentials(
          host: host,
          username: _user.text.trim(),
          password: _pass.text,
          domain: _domain.text.trim(),
        ),
      );
      await store.setHost(_id, host);
      await store.setAdminUrl(_id, _admin.text);
      await NasSmb.instance.connect(_id);
      _resultOk = true;
      _result = 'Connexion réussie. Réglages enregistrés.';
    } catch (e) {
      _resultOk = false;
      _result = 'Réglages enregistrés, mais la connexion a échoué :\n${errorMessage(e)}';
    } finally {
      NasStatus.instance.check(_id);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: Text('Retirer « ${nasDef(_id).label} » ?'),
        content: const Text(
            'Le NAS est retiré de l\'appli : adresse, identifiants (fichiers et admin) '
            'et favoris sont effacés de ce téléphone.\n\n'
            'Aucun fichier du NAS n\'est touché. Vous pourrez le rajouter plus tard.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Retirer')),
        ],
      ),
    );
    if (ok != true) return;
    await NasSmb.instance.deleteCredentials(_id).catchError((_) {});
    await AdminClient.forget(_id);
    await Store.instance.removeNas(_id);
    NasStatus.instance.checkAll();
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final def = _def;
    return Scaffold(
      appBar: AppBar(title: Text(_isNew ? 'Ajouter un NAS' : 'Réglages ${def.label}')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Aperçu de la carte.
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: AppTheme.gradientAt(_color),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(children: [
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
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(def.label,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                    Text(def.brandLabel, style: const TextStyle(color: Colors.white70)),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Nom affiché',
                hintText: _brandName(_brand),
                prefixIcon: const Icon(Icons.label_rounded),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            Text('Marque', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<NasBrand>(
                segments: const [
                  ButtonSegment(value: NasBrand.synology, label: Text('Synology')),
                  ButtonSegment(value: NasBrand.qnap, label: Text('QNAP')),
                  ButtonSegment(value: NasBrand.other, label: Text('Autre')),
                ],
                selected: {_brand},
                onSelectionChanged: (s) => setState(() => _brand = s.first),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(
                _brand == NasBrand.other
                    ? 'Fichiers en SMB 2/3. Pas de tableau de bord admin : seulement '
                        'l\'interface web si vous indiquez son adresse ci-dessous.'
                    : 'Fichiers en SMB 2/3 + tableau de bord d\'administration mobile.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 16),
            Text('Couleur', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (var i = 0; i < AppTheme.nasGradients.length; i++)
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => setState(() => _color = i),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: AppTheme.gradientAt(i),
                      shape: BoxShape.circle,
                      border: Border.all(
                          width: 3, color: _color == i ? cs.onSurface : Colors.transparent),
                    ),
                    child: _color == i ? const Icon(Icons.check_rounded, color: Colors.white) : null,
                  ),
                ),
            ]),
            const SizedBox(height: 16),
            Text('Icône', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (var i = 0; i < nasIcons.length; i++)
                ChoiceChip(
                  label: Icon(nasIcons[i], size: 20),
                  selected: _icon == i,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _icon = i),
                ),
            ]),
            const Divider(height: 40),
            Text('Connexion aux fichiers', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            TextFormField(
              controller: _host,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Adresse du NAS',
                hintText: '100.x.y.z ou nom-du-nas',
                helperText:
                    'Adresse Tailscale (100.x.y.z) ou nom MagicDNS :\nelle fonctionne chez vous comme à l\'extérieur.',
                helperMaxLines: 3,
                prefixIcon: Icon(Icons.lan_rounded),
              ),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Adresse obligatoire' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _user,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Utilisateur',
                helperText: 'Utilisez un compte dédié, non administrateur.',
                prefixIcon: Icon(Icons.person_rounded),
              ),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Utilisateur obligatoire' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _pass,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Mot de passe',
                prefixIcon: const Icon(Icons.key_rounded),
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Afficher' : 'Masquer',
                  icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: (v) => (v == null || v.isEmpty) ? 'Mot de passe obligatoire' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _domain,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Domaine (facultatif)',
                helperText: 'Laissez vide sauf si votre NAS est dans un domaine Windows.',
                prefixIcon: Icon(Icons.domain_rounded),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _admin,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: _brand == NasBrand.other
                    ? 'Interface d\'administration (adresse web)'
                    : 'Interface d\'administration (facultatif)',
                hintText: switch (_brand) {
                  NasBrand.synology => 'https://adresse:5001 (par défaut)',
                  NasBrand.qnap => 'https://adresse:443 (par défaut)',
                  NasBrand.other => 'https://adresse:port',
                },
                helperText: _brand == NasBrand.other
                    ? 'Laissez vide si votre NAS n\'en a pas.'
                    : 'Laissez vide pour l\'adresse par défaut de ${def.adminName}. '
                        'Activez la double authentification sur le compte admin du NAS.',
                helperMaxLines: 3,
                prefixIcon: const Icon(Icons.admin_panel_settings_rounded),
              ),
              validator: (v) {
                final s = (v ?? '').trim();
                if (s.isEmpty) return null;
                final u = Uri.tryParse(s);
                if (u == null || !(u.scheme == 'https' || u.scheme == 'http') || u.host.isEmpty) {
                  return 'Adresse du type https://100.x.y.z:5001';
                }
                return null;
              },
            ),
            const SizedBox(height: 24),
            if (_result != null)
              Card(
                color: _resultOk ? cs.secondaryContainer : cs.errorContainer,
                child: Padding(padding: const EdgeInsets.all(14), child: Text(_result!)),
              ),
            const SizedBox(height: 12),
            SizedBox(
              height: 56,
              child: FilledButton.icon(
                onPressed: _busy ? null : _save,
                icon: _busy
                    ? const SizedBox(
                        width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.check_rounded),
                label: Text(_isNew ? 'Ajouter et tester' : 'Enregistrer et tester'),
              ),
            ),
            const SizedBox(height: 12),
            if (!_isNew)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: cs.error),
                onPressed: _busy ? null : _delete,
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Retirer ce NAS de l\'appli'),
              ),
            const SizedBox(height: 12),
            Text(
              'Les identifiants sont chiffrés dans le '
              '${Theme.of(context).platform == TargetPlatform.iOS ? 'Trousseau iOS' : 'Keystore Android'} '
              'et exclus des sauvegardes.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
