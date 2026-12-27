import 'dart:convert';
import 'dart:io';

/// Version de l'appli : à garder identique à « version: » dans pubspec.yaml.
const appVersion = '1.4.0';

const _repo = 'gernone90/mes_nas';

class UpdateInfo {
  UpdateInfo(this.version, this.pageUrl, this.apkUrl, this.notes);
  final String version;
  final String pageUrl;
  final String? apkUrl;
  final String notes;
  bool get isNewer => compareVersions(version, appVersion) > 0;
}

int compareVersions(String a, String b) {
  List<int> parse(String v) => v
      .replaceFirst(RegExp(r'^v'), '')
      .split('+')
      .first
      .split('.')
      .map((s) => int.tryParse(s) ?? 0)
      .toList();
  final x = parse(a), y = parse(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Dernière version publiée sur GitHub (« Releases » du dépôt public).
/// Aucune donnée personnelle n'est envoyée : simple lecture publique.
Future<UpdateInfo?> fetchLatestRelease() async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await c.getUrl(Uri.parse('https://api.github.com/repos/$_repo/releases/latest'));
    req.headers.set('Accept', 'application/vnd.github+json');
    req.headers.set('User-Agent', 'MesNAS');
    final res = await req.close().timeout(const Duration(seconds: 12));
    if (res.statusCode == 404) return null; // aucune version publiée
    if (res.statusCode != 200) throw Exception('GitHub a répondu ${res.statusCode}');
    final j = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    String? apk;
    for (final a in (j['assets'] as List? ?? const [])) {
      final name = (a as Map)['name']?.toString() ?? '';
      if (name.endsWith('.apk')) apk = a['browser_download_url']?.toString();
    }
    return UpdateInfo(
      (j['tag_name'] ?? '').toString(),
      (j['html_url'] ?? 'https://github.com/$_repo/releases').toString(),
      apk,
      (j['body'] ?? '').toString(),
    );
  } finally {
    c.close(force: true);
  }
}
