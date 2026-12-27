import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Les deux NAS gérés par l'appli.
class NasDef {
  const NasDef(this.id, this.label, this.icon);
  final String id;
  final String label;
  final IconData icon;
}

const nasDefs = [
  NasDef('qnap', 'QNAP', Icons.dns_rounded),
  NasDef('synology', 'Synology', Icons.storage_rounded),
];

NasDef nasDef(String id) => nasDefs.firstWhere((n) => n.id == id);

enum SortField { name, date, size }

class Favorite {
  Favorite({
    required this.nasId,
    required this.share,
    required this.path,
    required this.isDir,
    this.size = 0,
  });
  final String nasId;
  final String share;
  final String path; // chemin dans le partage, '' = racine
  final bool isDir;
  final int size;

  String get key => '$nasId|$share|$path';
  String get name =>
      path.isEmpty ? share : path.split('/').where((s) => s.isNotEmpty).last;

  Map<String, Object?> toJson() =>
      {'nasId': nasId, 'share': share, 'path': path, 'isDir': isDir, 'size': size};

  factory Favorite.fromJson(Map<String, dynamic> j) => Favorite(
        nasId: j['nasId'] as String,
        share: j['share'] as String,
        path: j['path'] as String,
        isDir: j['isDir'] as bool,
        size: (j['size'] as num?)?.toInt() ?? 0,
      );
}

/// Réglages non sensibles (aucun mot de passe ici : ceux-ci sont dans
/// l'Android Keystore / le Trousseau iOS via le plugin natif).
class Store extends ChangeNotifier {
  Store._();
  static final Store instance = Store._();
  late SharedPreferences _p;

  Future<void> init() async {
    _p = await SharedPreferences.getInstance();
  }

  SharedPreferences get prefs => _p;

  // ----- NAS -----
  String? host(String nasId) => _p.getString('host_$nasId');
  bool isConfigured(String nasId) => (host(nasId) ?? '').isNotEmpty;

  Future<void> setHost(String nasId, String? host) async {
    if (host == null) {
      await _p.remove('host_$nasId');
    } else {
      await _p.setString('host_$nasId', host);
    }
    notifyListeners();
  }

  /// URL de l'interface d'administration (DSM / QTS).
  String defaultAdminUrl(String nasId) {
    final h = host(nasId) ?? '';
    return nasId == 'synology' ? 'https://$h:5001' : 'https://$h:443';
  }

  String adminUrl(String nasId) {
    final custom = _p.getString('admin_$nasId');
    return (custom == null || custom.isEmpty) ? defaultAdminUrl(nasId) : custom;
  }

  bool hasCustomAdminUrl(String nasId) => (_p.getString('admin_$nasId') ?? '').isNotEmpty;

  Future<void> setAdminUrl(String nasId, String? url) async {
    if (url == null || url.trim().isEmpty) {
      await _p.remove('admin_$nasId');
    } else {
      await _p.setString('admin_$nasId', url.trim());
    }
    notifyListeners();
  }

  /// Empreinte SHA-256 du certificat accepté pour l'interface d'admin (hôte:port).
  String? certPin(String host, int port) => _p.getString('pin_${host.toLowerCase()}:$port');
  Future<void> setCertPin(String host, int port, String fingerprint) =>
      _p.setString('pin_${host.toLowerCase()}:$port', fingerprint);

  // ----- Personnalisation -----
  /// Couleur principale de l'appli (index dans AppTheme.accents).
  int get accent => _p.getInt('accent') ?? 0;
  Future<void> setAccent(int i) async {
    await _p.setInt('accent', i);
    notifyListeners();
  }

  /// Miniatures : 0 = Wi-Fi seulement, 1 = toujours, 2 = jamais de téléchargement.
  int get thumbMode => _p.getInt('thumbMode') ?? 0;
  Future<void> setThumbMode(int m) async {
    await _p.setInt('thumbMode', m);
    notifyListeners();
  }

  /// Afficher les fichiers cachés et dossiers système (@eaDir, #recycle…).
  bool get showHidden => _p.getBool('showHidden') ?? false;
  Future<void> setShowHidden(bool v) async {
    await _p.setBool('showHidden', v);
    notifyListeners();
  }

  /// Délai avant reverrouillage après passage en arrière-plan (minutes, 0 = immédiat).
  int get relockMinutes => _p.getInt('relockMinutes') ?? 5;
  Future<void> setRelockMinutes(int m) async {
    await _p.setInt('relockMinutes', m);
    notifyListeners();
  }

  /// Afficher la rangée « Accès rapide » (favoris) sur l'accueil.
  bool get showQuickAccess => _p.getBool('quickAccess') ?? true;
  Future<void> setShowQuickAccess(bool v) async {
    await _p.setBool('quickAccess', v);
    notifyListeners();
  }

  // ----- Affichage grille / liste -----
  bool get gridView => _p.getBool('gridView') ?? false;
  Future<void> setGridView(bool v) async {
    await _p.setBool('gridView', v);
    notifyListeners();
  }

  /// Partages saisis à la main (si l'énumération automatique échoue).
  List<String> manualShares(String nasId) =>
      _p.getStringList('shares_$nasId') ?? const [];

  Future<void> addManualShare(String nasId, String share) async {
    final l = {...manualShares(nasId), share}.toList()..sort();
    await _p.setStringList('shares_$nasId', l);
    notifyListeners();
  }

  Future<void> removeManualShare(String nasId, String share) async {
    final l = manualShares(nasId).where((s) => s != share).toList();
    await _p.setStringList('shares_$nasId', l);
    notifyListeners();
  }

  // ----- Tri -----
  SortField get sortField =>
      SortField.values[(_p.getInt('sortField') ?? 0).clamp(0, SortField.values.length - 1)];
  bool get sortAscending => _p.getBool('sortAsc') ?? true;

  Future<void> setSort(SortField f, bool asc) async {
    await _p.setInt('sortField', f.index);
    await _p.setBool('sortAsc', asc);
    notifyListeners();
  }

  // ----- Thème -----
  ThemeMode get themeMode => ThemeMode.values[_p.getInt('theme') ?? 0];
  Future<void> setThemeMode(ThemeMode m) async {
    await _p.setInt('theme', m.index);
    notifyListeners();
  }

  // ----- Favoris -----
  List<Favorite> get favorites => (_p.getStringList('favorites') ?? const [])
      .map((s) => Favorite.fromJson(jsonDecode(s) as Map<String, dynamic>))
      .toList();

  bool isFavorite(String nasId, String share, String path) =>
      favorites.any((f) => f.key == '$nasId|$share|$path');

  Future<void> toggleFavorite(Favorite fav) async {
    final l = favorites;
    final i = l.indexWhere((f) => f.key == fav.key);
    if (i >= 0) {
      l.removeAt(i);
    } else {
      l.add(fav);
    }
    await _p.setStringList('favorites', l.map((f) => jsonEncode(f.toJson())).toList());
    notifyListeners();
  }
}
