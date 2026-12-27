import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/errors.dart';
import '../core/store.dart';
import '../services/nas_status.dart';

class NasSettingsScreen extends StatefulWidget {
  const NasSettingsScreen({super.key, required this.nasId});
  final String nasId;

  @override
  State<NasSettingsScreen> createState() => _NasSettingsScreenState();
}

class _NasSettingsScreenState extends State<NasSettingsScreen> {
  final _form = GlobalKey<FormState>();
  final _host = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _domain = TextEditingController();
  final _admin = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _result;
  bool _resultOk = false;

  @override
  void initState() {
    super.initState();
    _admin.text = Store.instance.hasCustomAdminUrl(widget.nasId)
        ? Store.instance.adminUrl(widget.nasId)
        : '';
    _load();
  }

  Future<void> _load() async {
    final c = await NasSmb.instance.loadCredentials(widget.nasId).catchError((_) => null);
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
    _host.dispose();
    _user.dispose();
    _pass.dispose();
    _domain.dispose();
    _admin.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _result = null;
    });
    final host = _host.text.trim();
    try {
      await NasSmb.instance.saveCredentials(
        widget.nasId,
        SmbCredentials(
          host: host,
          username: _user.text.trim(),
          password: _pass.text,
          domain: _domain.text.trim(),
        ),
      );
      await Store.instance.setHost(widget.nasId, host);
      await Store.instance.setAdminUrl(widget.nasId, _admin.text);
      await NasSmb.instance.connect(widget.nasId);
      _resultOk = true;
      _result = 'Connexion réussie. Réglages enregistrés.';
      NasStatus.instance.check(widget.nasId);
    } catch (e) {
      _resultOk = false;
      _result = 'Réglages enregistrés, mais la connexion a échoué :\n${errorMessage(e)}';
      NasStatus.instance.check(widget.nasId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Oublier ce NAS ?'),
        content: const Text(
            'L\'adresse et les identifiants seront effacés de ce téléphone. '
            'Aucun fichier du NAS n\'est touché.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Oublier')),
        ],
      ),
    );
    if (ok != true) return;
    await NasSmb.instance.deleteCredentials(widget.nasId);
    await Store.instance.setHost(widget.nasId, null);
    NasStatus.instance.check(widget.nasId);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final def = nasDef(widget.nasId);
    return Scaffold(
      appBar: AppBar(title: Text('Réglages ${def.label}')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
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
                border: OutlineInputBorder(),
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
                border: OutlineInputBorder(),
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
                border: const OutlineInputBorder(),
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
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.domain_rounded),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _admin,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Interface d\'administration (facultatif)',
                hintText: widget.nasId == 'synology'
                    ? 'https://adresse:5001 (par défaut)'
                    : 'https://adresse:443 (par défaut)',
                helperText: 'Laissez vide pour l\'adresse par défaut de '
                    '${widget.nasId == 'synology' ? 'DSM' : 'QTS'}. '
                    'Les identifiants admin ne sont jamais enregistrés par l\'appli : '
                    'activez la double authentification sur le compte admin du NAS.',
                helperMaxLines: 4,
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
                color: _resultOk
                    ? Theme.of(context).colorScheme.secondaryContainer
                    : Theme.of(context).colorScheme.errorContainer,
                child: Padding(padding: const EdgeInsets.all(12), child: Text(_result!)),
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
                label: const Text('Enregistrer et tester'),
              ),
            ),
            const SizedBox(height: 12),
            if (Store.instance.isConfigured(widget.nasId))
              TextButton.icon(
                onPressed: _busy ? null : _forget,
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Oublier ce NAS sur ce téléphone'),
              ),
            const SizedBox(height: 8),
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
