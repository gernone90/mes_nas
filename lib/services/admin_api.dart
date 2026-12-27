import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/store.dart';

/// Certificat du NAS inconnu : l'utilisateur doit vérifier l'empreinte.
class CertUntrusted implements Exception {
  CertUntrusted(this.host, this.port, this.fingerprint, {this.changed = false});
  final String host;
  final int port;
  final String fingerprint;

  /// true si un autre certificat avait déjà été accepté pour cette adresse.
  final bool changed;
}

class AdminError implements Exception {
  AdminError(this.message, {this.needOtp = false, this.sessionExpired = false});
  final String message;
  final bool needOtp;
  final bool sessionExpired;
  @override
  String toString() => message;
}

class AdminVolume {
  AdminVolume(this.name, this.total, this.used, this.status);
  final String name;
  final int total;
  final int used;
  final String? status;
  double get ratio => total > 0 ? (used / total).clamp(0, 1).toDouble() : 0;
}

class AdminDisk {
  AdminDisk(this.name, this.model, this.status, this.tempC, this.size);
  final String name;
  final String? model;
  final String? status;
  final double? tempC;
  final int? size;
}

class AdminStats {
  String? model;
  String? version;
  String? hostname;
  Duration? uptime;
  double? cpu; // %
  int? memTotal; // octets
  int? memUsed; // octets
  double? tempC;
  List<AdminVolume> volumes = [];
  List<AdminDisk> disks = [];
}

String certFingerprint(X509Certificate c) =>
    sha256.convert(c.der).bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(':');

/// Client HTTP(S) vers l'interface d'admin du NAS, avec épinglage du certificat
/// (accepté une fois par l'utilisateur, puis vérifié à chaque connexion).
class PinnedHttp {
  PinnedHttp(this.base) {
    _c = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = 'MesNAS'
      ..badCertificateCallback = (cert, host, port) {
        if (host.toLowerCase() != base.host.toLowerCase()) return false;
        final fp = certFingerprint(cert);
        _lastFp = fp;
        return fp == Store.instance.certPin(base.host, base.port);
      };
  }

  final Uri base;
  late final HttpClient _c;
  String? _lastFp;

  Future<String> send(String path, {Map<String, String>? query, Map<String, String>? form}) async {
    final uri = base.replace(path: path, queryParameters: query);
    try {
      final req = form == null ? await _c.getUrl(uri) : await _c.postUrl(uri);
      if (form != null) {
        req.headers.contentType =
            ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
        req.write(Uri(queryParameters: form).query);
      }
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 20));
      if (res.statusCode >= 400) throw AdminError('Le NAS a répondu ${res.statusCode}.');
      return body;
    } on HandshakeException {
      final fp = _lastFp;
      if (fp != null) {
        throw CertUntrusted(base.host, base.port, fp,
            changed: Store.instance.certPin(base.host, base.port) != null);
      }
      throw AdminError('Connexion sécurisée impossible avec le NAS.');
    } on SocketException {
      throw AdminError('NAS injoignable. Vérifiez Tailscale et l\'adresse de l\'interface '
          'd\'administration dans les réglages.');
    } on TimeoutException {
      throw AdminError('Le NAS ne répond pas (délai dépassé).');
    }
  }

  void close() => _c.close(force: true);
}

/// Base commune Synology / QNAP.
abstract class AdminClient {
  AdminClient(Uri base) : http = PinnedHttp(base);

  final PinnedHttp http;
  Uri get base => http.base;

  static AdminClient forNas(String nasId) {
    final u = Uri.parse(Store.instance.adminUrl(nasId));
    final base = Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null);
    return switch (nasDef(nasId).brand) {
      NasBrand.synology => SynologyAdmin(base),
      NasBrand.qnap => QnapAdmin(base),
      NasBrand.other => throw AdminError('Tableau de bord disponible uniquement pour Synology et QNAP.'),
    };
  }

  /// Renvoie éventuellement un jeton d'appareil (Synology) à mémoriser pour
  /// éviter de redemander le code de double authentification.
  Future<String?> login(String user, String password, {String? otp, String? deviceToken});
  Future<AdminStats> stats();
  Future<void> logout();

  void close() => http.close();

  // ---------- Identifiants mémorisés (Keystore / Trousseau) ----------
  static String _key(String nasId) => 'admin_$nasId';

  static Future<SmbCredentials?> remembered(String nasId) =>
      NasSmb.instance.loadCredentials(_key(nasId)).catchError((_) => null);

  static Future<void> remember(String nasId, String user, String pass, String? deviceToken) =>
      NasSmb.instance.saveCredentials(
          _key(nasId),
          SmbCredentials(
              host: Store.instance.host(nasId) ?? '',
              username: user,
              password: pass,
              domain: deviceToken ?? ''));

  static Future<void> forget(String nasId) =>
      NasSmb.instance.deleteCredentials(_key(nasId)).catchError((_) {});
}

num? _num(Object? v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v.replaceAll(RegExp(r'[^0-9.\-]'), ''));
  return null;
}

// =====================================================================
// Synology DSM : API Web officielle (/webapi/entry.cgi).
// =====================================================================
class SynologyAdmin extends AdminClient {
  SynologyAdmin(super.base);

  String? _sid;

  Map<String, dynamic> _decode(String body) {
    final j = jsonDecode(body);
    if (j is! Map<String, dynamic>) throw AdminError('Réponse inattendue du NAS.');
    return j;
  }

  @override
  Future<String?> login(String user, String password, {String? otp, String? deviceToken}) async {
    final form = {
      'api': 'SYNO.API.Auth',
      'version': '6',
      'method': 'login',
      'account': user,
      'passwd': password,
      'session': 'MesNAS',
      'format': 'sid',
      if (otp != null && otp.isNotEmpty) ...{
        'otp_code': otp,
        'enable_device_token': 'yes',
        'device_name': 'Mes NAS',
      },
      if (deviceToken != null && deviceToken.isNotEmpty) 'device_id': deviceToken,
    };
    final j = _decode(await http.send('/webapi/entry.cgi', form: form));
    if (j['success'] != true) {
      final code = (j['error'] as Map?)?['code'];
      throw switch (code) {
        400 => AdminError('Identifiant ou mot de passe incorrect.'),
        401 => AdminError('Ce compte est désactivé.'),
        402 => AdminError('Ce compte n\'a pas le droit de se connecter à DSM.'),
        403 => AdminError('Code de double authentification requis.', needOtp: true),
        404 => AdminError('Code de double authentification incorrect.', needOtp: true),
        406 => AdminError('DSM impose d\'activer la double authentification pour ce compte : '
            'faites-le une fois depuis l\'interface complète.'),
        407 => AdminError('Adresse bloquée par DSM après trop d\'essais. Réessayez plus tard.'),
        408 || 409 || 410 =>
          AdminError('Mot de passe expiré : changez-le depuis l\'interface complète.'),
        _ => AdminError('Connexion refusée par DSM (code $code).'),
      };
    }
    final data = j['data'] as Map<String, dynamic>;
    _sid = data['sid'] as String?;
    return (data['did'] as String?) ?? deviceToken;
  }

  Future<Map<String, dynamic>> _call(String api, String method, {int version = 1}) async {
    final sid = _sid;
    if (sid == null) throw AdminError('Session expirée.', sessionExpired: true);
    final j = _decode(await http.send('/webapi/entry.cgi', query: {
      'api': api,
      'version': '$version',
      'method': method,
      '_sid': sid,
    }));
    if (j['success'] != true) {
      final code = (j['error'] as Map?)?['code'];
      if (code == 105) {
        throw AdminError('Ce compte n\'est pas administrateur du NAS : '
            'le tableau de bord nécessite un compte du groupe « administrators ».');
      }
      if (code == 106 || code == 107 || code == 119) {
        _sid = null;
        throw AdminError('Session expirée.', sessionExpired: true);
      }
      throw AdminError('DSM a refusé la requête $api (code $code).');
    }
    return (j['data'] as Map<String, dynamic>?) ?? {};
  }

  @override
  Future<AdminStats> stats() async {
    final s = AdminStats();
    final info = await _call('SYNO.Core.System', 'info');
    s.model = info['model']?.toString();
    s.version = info['firmware_ver']?.toString();
    s.hostname = (info['server_name'] ?? info['hostname'])?.toString();
    s.tempC = _num(info['sys_temp'])?.toDouble();
    final up = info['up_time']?.toString();
    if (up != null) {
      final p = up.split(':').map(int.tryParse).toList();
      if (p.length == 3 && p.every((e) => e != null)) {
        s.uptime = Duration(hours: p[0]!, minutes: p[1]!, seconds: p[2]!);
      }
    }

    final u = await _call('SYNO.Core.System.Utilization', 'get');
    final cpu = u['cpu'] as Map<String, dynamic>?;
    if (cpu != null) {
      s.cpu = ((_num(cpu['user_load']) ?? 0) +
              (_num(cpu['system_load']) ?? 0) +
              (_num(cpu['other_load']) ?? 0))
          .toDouble()
          .clamp(0, 100);
    }
    final mem = u['memory'] as Map<String, dynamic>?;
    if (mem != null) {
      final totalKb = _num(mem['total_real'])?.toInt();
      final usage = _num(mem['real_usage'])?.toDouble();
      if (totalKb != null) {
        s.memTotal = totalKb * 1024;
        if (usage != null) {
          s.memUsed = (s.memTotal! * usage / 100).round();
        } else {
          final avail = _num(mem['avail_real'])?.toInt();
          if (avail != null) s.memUsed = (totalKb - avail) * 1024;
        }
      }
    }

    try {
      final st = await _call('SYNO.Storage.CGI.Storage', 'load_info');
      for (final v in (st['volumes'] as List? ?? const [])) {
        if (v is! Map) continue;
        final size = v['size'] as Map?;
        final total = _num(size?['total'])?.toInt() ?? 0;
        final used = _num(size?['used'])?.toInt() ?? 0;
        final path = v['vol_path']?.toString() ?? v['id']?.toString() ?? 'Volume';
        final name = (v['display_name'] ?? v['desc'])?.toString();
        s.volumes.add(AdminVolume(
            (name == null || name.isEmpty) ? path.replaceFirst('/', '') : name,
            total,
            used,
            v['status']?.toString()));
      }
      for (final d in (st['disks'] as List? ?? const [])) {
        if (d is! Map) continue;
        s.disks.add(AdminDisk(
          (d['longName'] ?? d['name'] ?? d['id'] ?? 'Disque').toString(),
          d['model']?.toString().trim(),
          (d['overview_status'] ?? d['status'])?.toString(),
          _num(d['temp'])?.toDouble(),
          _num(d['size_total'])?.toInt(),
        ));
      }
    } on AdminError catch (e) {
      if (e.sessionExpired) rethrow;
      // Stockage indisponible : on affiche le reste.
    }
    return s;
  }

  @override
  Future<void> logout() async {
    if (_sid == null) return;
    try {
      await http.send('/webapi/entry.cgi', query: {
        'api': 'SYNO.API.Auth',
        'version': '6',
        'method': 'logout',
        'session': 'MesNAS',
        '_sid': _sid!,
      });
    } catch (_) {}
    _sid = null;
  }
}

// =====================================================================
// QNAP QTS : CGI de l'interface web (authLogin.cgi, manaRequest.cgi).
// Non testé sur un QNAP réel au moment de l'écriture.
// =====================================================================
class QnapAdmin extends AdminClient {
  QnapAdmin(super.base);

  String? _sid;

  static String? _tag(String xml, String tag) {
    final m = RegExp('<$tag>(?:<!\\[CDATA\\[)?(.*?)(?:\\]\\]>)?</$tag>', dotAll: true)
        .firstMatch(xml);
    return m?.group(1)?.trim();
  }

  static List<String> _blocks(String xml, String tag) => RegExp('<$tag>(.*?)</$tag>', dotAll: true)
      .allMatches(xml)
      .map((m) => m.group(1)!)
      .toList();

  @override
  Future<String?> login(String user, String password, {String? otp, String? deviceToken}) async {
    final xml = await http.send('/cgi-bin/authLogin.cgi', form: {
      'user': user,
      'pwd': base64.encode(utf8.encode(password)),
      'serviceKey': '1',
      if (otp != null && otp.isNotEmpty) 'security_code': otp,
    });
    if (_tag(xml, 'authPassed') != '1') {
      if (_tag(xml, 'need_2sv') == '1' || _tag(xml, 'need_2sv_code') == '1') {
        throw AdminError(
            otp == null ? 'Code de vérification en deux étapes requis.' : 'Code incorrect.',
            needOtp: true);
      }
      throw AdminError('Identifiant ou mot de passe incorrect (ou compte bloqué).');
    }
    _sid = _tag(xml, 'authSid');
    if (_tag(xml, 'isAdmin') == '0') {
      throw AdminError('Ce compte n\'est pas administrateur du QNAP.');
    }
    return null;
  }

  Future<String> _get(String path, Map<String, String> q) async {
    final sid = _sid;
    if (sid == null) throw AdminError('Session expirée.', sessionExpired: true);
    final xml = await http.send(path, query: {...q, 'sid': sid});
    if (_tag(xml, 'authPassed') == '0') {
      _sid = null;
      throw AdminError('Session expirée.', sessionExpired: true);
    }
    return xml;
  }

  @override
  Future<AdminStats> stats() async {
    final s = AdminStats();
    final x = await _get('/cgi-bin/management/manaRequest.cgi',
        {'subfunc': 'sysinfo', 'hd': 'no', 'multicpu': '1'});
    s.model = _tag(x, 'displayModelName') ?? _tag(x, 'modelName');
    final ver = _tag(x, 'version');
    final build = _tag(x, 'build');
    s.version = ver == null ? null : 'QTS $ver${build == null ? '' : ' ($build)'}';
    s.hostname = _tag(x, 'server_name') ?? _tag(x, 'hostname');
    s.cpu = _num(_tag(x, 'cpu_usage'))?.toDouble();
    final totalMb = _num(_tag(x, 'total_memory'))?.toDouble();
    final freeMb = _num(_tag(x, 'free_memory'))?.toDouble();
    if (totalMb != null) {
      s.memTotal = (totalMb * 1024 * 1024).round();
      if (freeMb != null) s.memUsed = ((totalMb - freeMb) * 1024 * 1024).round();
    }
    s.tempC = _num(_tag(x, 'sys_tempc'))?.toDouble() ?? _num(_tag(x, 'cpu_tempc'))?.toDouble();
    final d = _num(_tag(x, 'uptime_day'))?.toInt();
    final h = _num(_tag(x, 'uptime_hour'))?.toInt();
    final m = _num(_tag(x, 'uptime_min'))?.toInt();
    if (d != null || h != null || m != null) {
      s.uptime = Duration(days: d ?? 0, hours: h ?? 0, minutes: m ?? 0);
    }

    try {
      final v = await _get('/cgi-bin/management/chartReq.cgi',
          {'chart_func': 'disk_usage', 'disk_select': 'all', 'include': 'all'});
      final labels = <String, String>{};
      for (final b in _blocks(v, 'volume')) {
        final id = _tag(b, 'volumeValue');
        final label = _tag(b, 'volumeLabel');
        if (id != null && label != null) labels[id] = label;
      }
      for (final b in _blocks(v, 'volumeUse')) {
        final id = _tag(b, 'volumeValue') ?? '';
        final total = _num(_tag(b, 'total_size'))?.toInt() ?? 0;
        final free = _num(_tag(b, 'free_size'))?.toInt() ?? 0;
        if (total <= 0) continue;
        s.volumes.add(AdminVolume(labels[id] ?? 'Volume $id', total, total - free, null));
      }
    } on AdminError catch (e) {
      if (e.sessionExpired) rethrow;
    }
    return s;
  }

  @override
  Future<void> logout() async {
    if (_sid == null) return;
    try {
      await http.send('/cgi-bin/authLogout.cgi', query: {'sid': _sid!});
    } catch (_) {}
    _sid = null;
  }
}
