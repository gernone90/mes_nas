import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/store.dart';
import '../services/admin_api.dart';
import 'home_screen.dart' show openNasAdmin;
import 'theme.dart';
import 'widgets.dart';

/// Administration en vue mobile : état du NAS (processeur, mémoire, température,
/// volumes, disques) via l'API du NAS, avec accès à l'interface complète.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.nasId});
  final String nasId;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  late AdminClient _client = AdminClient.forNas(widget.nasId);
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _otp = TextEditingController();
  bool _remember = true;
  bool _obscure = true;
  bool _needOtp = false;
  bool _busy = false;
  bool _loggedIn = false;
  String? _error;
  String? _deviceToken;
  AdminStats? _stats;
  Timer? _timer;

  NasDef get _def => nasDef(widget.nasId);
  String get _adminName => widget.nasId == 'synology' ? 'DSM' : 'QTS';

  @override
  void initState() {
    super.initState();
    _autoLogin();
  }

  @override
  void dispose() {
    _timer?.cancel();
    // Fermeture de la session d'admin en quittant l'écran.
    final c = _client;
    c.logout().whenComplete(c.close);
    _user.dispose();
    _pass.dispose();
    _otp.dispose();
    super.dispose();
  }

  Future<void> _autoLogin() async {
    final saved = await AdminClient.remembered(widget.nasId);
    if (!mounted || saved == null) return;
    _user.text = saved.username;
    _pass.text = saved.password;
    _deviceToken = saved.domain.isEmpty ? null : saved.domain;
    await _login(auto: true);
  }

  Future<void> _login({bool auto = false}) async {
    if (_user.text.trim().isEmpty || _pass.text.isEmpty) {
      setState(() => _error = 'Saisissez l\'identifiant et le mot de passe administrateur.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final did = await _client.login(_user.text.trim(), _pass.text,
          otp: _needOtp ? _otp.text.trim() : null, deviceToken: _deviceToken);
      _deviceToken = did ?? _deviceToken;
      if (_remember) {
        await AdminClient.remember(widget.nasId, _user.text.trim(), _pass.text, _deviceToken);
      } else {
        await AdminClient.forget(widget.nasId);
      }
      _otp.clear();
      _needOtp = false;
      _loggedIn = true;
      await _refresh();
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh(quiet: true));
    } on CertUntrusted catch (c) {
      if (await _confirmCert(c)) {
        await Store.instance.setCertPin(c.host, c.port, c.fingerprint);
        _client.close();
        _client = AdminClient.forNas(widget.nasId);
        if (mounted) setState(() => _busy = false);
        return _login(auto: auto);
      }
      _error = 'Certificat refusé : connexion annulée.';
    } on AdminError catch (e) {
      _needOtp = e.needOtp;
      _error = e.message;
    } catch (e) {
      _error = 'Erreur : $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh({bool quiet = false}) async {
    if (!_loggedIn) return;
    try {
      final s = await _client.stats();
      if (mounted) setState(() => _stats = s);
    } on AdminError catch (e) {
      if (e.sessionExpired) {
        _timer?.cancel();
        if (mounted) setState(() => _loggedIn = false);
        // Reconnexion silencieuse si les identifiants sont mémorisés.
        if (_pass.text.isNotEmpty) await _login(auto: true);
      } else if (!quiet && mounted) {
        setState(() => _error = e.message);
      }
    } catch (_) {}
  }

  Future<void> _logout() async {
    _timer?.cancel();
    await _client.logout();
    await AdminClient.forget(widget.nasId);
    _pass.clear();
    _deviceToken = null;
    if (mounted) {
      setState(() {
        _loggedIn = false;
        _stats = null;
      });
    }
  }

  Future<bool> _confirmCert(CertUntrusted c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(c.changed ? Icons.gpp_bad_rounded : Icons.verified_user_rounded),
        title: Text(c.changed ? 'Le certificat du NAS a changé !' : 'Certificat du NAS'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(c.changed
                  ? 'Le certificat présenté par ${c.host} n\'est plus celui accepté la dernière '
                      'fois. C\'est normal seulement si vous avez renouvelé le certificat du NAS.'
                  : '${c.host} utilise un certificat auto-signé (normal pour un NAS). '
                      'Acceptez-le seulement si vous êtes connecté via Tailscale ou chez vous.'),
              const SizedBox(height: 12),
              const Text('Empreinte SHA-256 :', style: TextStyle(fontWeight: FontWeight.w600)),
              SelectableText(c.fingerprint,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Refuser')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Faire confiance')),
        ],
      ),
    );
    return ok == true;
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () => _loggedIn ? _refresh() : _login(),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _header(context)),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              sliver: SliverList.list(
                children: _loggedIn && _stats != null
                    ? _dashboard(context, _stats!)
                    : _loggedIn
                        ? [const Padding(
                            padding: EdgeInsets.all(48),
                            child: Center(child: CircularProgressIndicator()))]
                        : [_loginCard(context)],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final s = _stats;
    return Container(
      decoration: BoxDecoration(
        gradient: AppTheme.nasGradient(widget.nasId),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 16, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const BackButton(color: Colors.white),
                const Spacer(),
                if (_loggedIn)
                  IconButton(
                    tooltip: 'Se déconnecter',
                    onPressed: _logout,
                    icon: const Icon(Icons.logout_rounded, color: Colors.white),
                  ),
              ]),
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Row(children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(Icons.admin_panel_settings_rounded,
                        color: Colors.white, size: 30),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Administration ${_def.label}',
                            style: const TextStyle(
                                color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                        Text(
                          s == null
                              ? _adminName
                              : [s.model, s.version].whereType<String>().join(' · '),
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white70),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                  onPressed: () => openNasAdmin(context, widget.nasId),
                  icon: const Icon(Icons.open_in_full_rounded, size: 18),
                  label: Text('Interface complète $_adminName'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _loginCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Connexion administrateur',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('Compte administrateur de $_adminName (différent du compte des fichiers).',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 16),
              TextField(
                controller: _user,
                autocorrect: false,
                autofillHints: const [AutofillHints.username],
                decoration: const InputDecoration(
                    labelText: 'Identifiant', prefixIcon: Icon(Icons.person_rounded)),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pass,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: const [AutofillHints.password],
                decoration: InputDecoration(
                  labelText: 'Mot de passe',
                  prefixIcon: const Icon(Icons.key_rounded),
                  suffixIcon: IconButton(
                    icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                onSubmitted: (_) => _needOtp ? null : _login(),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                child: _needOtp
                    ? Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: TextField(
                          controller: _otp,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          decoration: const InputDecoration(
                            labelText: 'Code de double authentification',
                            prefixIcon: Icon(Icons.pin_rounded),
                          ),
                          onSubmitted: (_) => _login(),
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _remember,
                onChanged: (v) => setState(() => _remember = v),
                title: const Text('Se souvenir sur ce téléphone'),
                subtitle: const Text('Chiffré, protégé par le verrouillage de l\'appli'),
              ),
              if (_error != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.errorContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(_error!, style: TextStyle(color: cs.onErrorContainer)),
                ),
                const SizedBox(height: 12),
              ],
              SizedBox(
                height: 54,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _login,
                  icon: _busy
                      ? const SizedBox(
                          width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.login_rounded),
                  label: const Text('Se connecter'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _dashboard(BuildContext context, AdminStats s) {
    final memRatio = (s.memTotal != null && s.memUsed != null && s.memTotal! > 0)
        ? s.memUsed! / s.memTotal!
        : null;
    return [
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      const SectionTitle('En direct'),
      Row(children: [
        Expanded(
          child: _GaugeCard(
            label: 'Processeur',
            icon: Icons.memory_rounded,
            ratio: s.cpu == null ? null : s.cpu! / 100,
            value: s.cpu == null ? '—' : '${s.cpu!.round()} %',
            color: const Color(0xFF2F6BFF),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _GaugeCard(
            label: 'Mémoire',
            icon: Icons.developer_board_rounded,
            ratio: memRatio,
            value: memRatio == null ? '—' : '${(memRatio * 100).round()} %',
            detail: s.memTotal == null
                ? null
                : '${formatSize(s.memUsed ?? 0)} / ${formatSize(s.memTotal!)}',
            color: const Color(0xFF8E4EC6),
          ),
        ),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: _InfoTile(
            icon: Icons.thermostat_rounded,
            label: 'Température',
            value: s.tempC == null ? '—' : '${s.tempC!.round()} °C',
            color: (s.tempC ?? 0) >= 60 ? const Color(0xFFE5484D) : const Color(0xFFF5A524),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _InfoTile(
            icon: Icons.timer_rounded,
            label: 'Allumé depuis',
            value: s.uptime == null ? '—' : _formatUptime(s.uptime!),
            color: const Color(0xFF17A673),
          ),
        ),
      ]),
      if (s.volumes.isNotEmpty) ...[
        const SectionTitle('Volumes'),
        for (final v in s.volumes) ...[_VolumeCard(volume: v), const SizedBox(height: 10)],
      ],
      if (s.disks.isNotEmpty) ...[
        const SectionTitle('Disques'),
        Card(
          child: Column(children: [
            for (final d in s.disks)
              ListTile(
                leading: const TypeIcon(name: 'disk', isDir: false, size: 42),
                title: Text(d.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text([
                  if (d.model != null && d.model!.isNotEmpty) d.model!,
                  if (d.size != null) formatSize(d.size!),
                  if (d.tempC != null) '${d.tempC!.round()} °C',
                ].join(' · ')),
                trailing: _StatusChip(status: d.status),
              ),
          ]),
        ),
      ],
      const SizedBox(height: 16),
      Text(
        'Actualisé toutes les 5 secondes. Pour les réglages avancés (utilisateurs, '
        'paquets, mises à jour), utilisez « Interface complète ».',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ];
  }

  static String _formatUptime(Duration d) {
    if (d.inDays > 0) return '${d.inDays} j ${d.inHours % 24} h';
    if (d.inHours > 0) return '${d.inHours} h ${d.inMinutes % 60} min';
    return '${d.inMinutes} min';
  }
}

class _GaugeCard extends StatelessWidget {
  const _GaugeCard({
    required this.label,
    required this.icon,
    required this.ratio,
    required this.value,
    required this.color,
    this.detail,
  });
  final String label;
  final IconData icon;
  final double? ratio;
  final String value;
  final String? detail;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          SizedBox(
            width: 96,
            height: 96,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: ratio ?? 0),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              builder: (context, r, _) => CustomPaint(
                painter: _RingPainter(r, color, color.withValues(alpha: 0.15)),
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 18, color: color),
                    Text(value,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  ]),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (detail != null)
            Text(detail!,
                style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
        ]),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.ratio, this.color, this.track);
  final double ratio;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 10.0;
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, -math.pi / 2, 2 * math.pi, false, p..color = track);
    if (ratio > 0) {
      canvas.drawArc(r, -math.pi / 2, 2 * math.pi * ratio.clamp(0, 1), false, p..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.ratio != ratio || old.color != color;
}

class _InfoTile extends StatelessWidget {
  const _InfoTile(
      {required this.icon, required this.label, required this.value, required this.color});
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: Theme.of(context).textTheme.bodySmall),
                Text(value,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
        ),
      );
}

class _VolumeCard extends StatelessWidget {
  const _VolumeCard({required this.volume});
  final AdminVolume volume;

  @override
  Widget build(BuildContext context) {
    final r = volume.ratio;
    final color = r >= 0.9
        ? const Color(0xFFE5484D)
        : r >= 0.75
            ? const Color(0xFFF5A524)
            : const Color(0xFF17A673);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.storage_rounded),
            const SizedBox(width: 10),
            Expanded(
              child: Text(volume.name,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
            if (volume.status != null) _StatusChip(status: volume.status),
          ]),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: r),
              duration: const Duration(milliseconds: 700),
              builder: (context, v, _) => LinearProgressIndicator(
                value: v,
                minHeight: 12,
                color: color,
                backgroundColor: color.withValues(alpha: 0.15),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${formatSize(volume.total - volume.used)} libres sur ${formatSize(volume.total)} '
            '· ${(r * 100).round()} % utilisés',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ]),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});
  final String? status;

  @override
  Widget build(BuildContext context) {
    final s = (status ?? '').toLowerCase();
    final (label, color) = switch (s) {
      'normal' || 'healthy' || 'ok' => ('Sain', const Color(0xFF17A673)),
      '' => ('—', Colors.grey),
      'warning' || 'attention' => ('Attention', const Color(0xFFF5A524)),
      'crashed' || 'failing' || 'critical' || 'degrade' || 'degraded' =>
        ('Problème', const Color(0xFFE5484D)),
      _ => (status!, Colors.grey),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(label,
          style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12)),
    );
  }
}
