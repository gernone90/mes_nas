import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Marque du NAS : détermine le tableau de bord d'administration disponible.
enum NasBrand { synology, qnap, other }

/// Icônes proposées pour un NAS.
const nasIcons = <IconData>[
  Icons.storage_rounded,
  Icons.dns_rounded,
  Icons.cloud_rounded,
  Icons.home_rounded,
  Icons.work_rounded,
  Icons.backup_rounded,
  Icons.photo_library_rounded,
  Icons.movie_rounded,
];

/// Un NAS configuré dans l'appli (liste modifiable par l'utilisateur).
class NasDef {
  const NasDef({
    required this.id,
    required this.label,
    required this.brand,
    this.iconIndex = 0,
    this.colorIndex = 0,
  });
  final String id;
  final String label;
  final NasBrand brand;
  final int iconIndex;
  final int colorIndex;

  IconData get icon => nasIcons[iconIndex.clamp(0, nasIcons.length - 1)];

  /// Nom de l'interface d'administration du fabricant.
  String get adminName => switch (brand) {
        NasBrand.synology => 'DSM',
        NasBrand.qnap => 'QTS',
        NasBrand.other => 'Administration',
      };

  String get brandLabel => switch (brand) {
        NasBrand.synology => 'Synology',
        NasBrand.qnap => 'QNAP',
        NasBrand.other => 'Autre',
      };

  NasDef copyWith({String? label, NasBrand? brand, int? iconIndex, int? colorIndex}) => NasDef(
        id: id,
        label: label ?? this.label,
        brand: brand ?? this.brand,
        iconIndex: iconIndex ?? this.iconIndex,
        colorIndex: colorIndex ?? this.colorIndex,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'label': label,
        'brand': brand.name,
        'icon': iconIndex,
        'color': colorIndex,
      };

  factory NasDef.fromJson(Map<String, dynamic> j) => NasDef(
        id: j['id'] as String,
        label: (j['label'] as String?) ?? 'NAS',
        brand: NasBrand.values.asNameMap()[j['brand']] ?? NasBrand.other,
        iconIndex: (j['icon'] as num?)?.toInt() ?? 0,
        colorIndex: (j['color'] as num?)?.toInt() ?? 0,
      );
}

/// Liste actuelle des NAS (dans l'ordre choisi).
List<NasDef> get nasDefs => Store.instance.nasList;

/// NAS par identifiant (avec repli si le NAS a été supprimé entre-temps).
NasDef nasDef(String id) => Store.instance.nasList.firstWhere(
      (n) => n.id == id,
      orElse: () => NasDef(id: id, label: 'NAS supprimé', brand: NasBrand.other, colorIndex: 5),
    );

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

  // ----- Liste des NAS -----
  // Par défaut (première installation ou mise à jour depuis la 1.3) : QNAP + Synology,
  // avec les mêmes identifiants qu'avant pour conserver adresses et mots de passe.
  static const _defaultNas = [
    NasDef(id: 'qnap', label: 'QNAP', brand: NasBrand.qnap, iconIndex: 1, colorIndex: 1),
    NasDef(id: 'synology', label: 'Synology', brand: NasBrand.synology, iconIndex: 0, colorIndex: 0),
  ];

  List<NasDef>? _nasCache;

  List<NasDef> get nasList {
    final c = _nasCache;
    if (c != null) return c;
    final raw = _p.getString('nas_list');
    final l = raw == null
        ? List<NasDef>.of(_defaultNas)
        : (jsonDecode(raw) as List).map((e) => NasDef.fromJson(e as Map<String, dynamic>)).toList();
    return _nasCache = List.unmodifiable(l);
  }

  Future<void> _saveNasList(List<NasDef> l) async {
    _nasCache = List.unmodifiable(l);
    await _p.setString('nas_list', jsonEncode(l.map((n) => n.toJson()).toList()));
    notifyListeners();
  }

  String newNasId() => 'nas_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  /// Ajoute le NAS, ou le met à jour s'il existe déjà.
  Future<void> saveNas(NasDef def) async {
    final l = List<NasDef>.of(nasList);
    final i = l.indexWhere((n) => n.id == def.id);
    if (i >= 0) {
      l[i] = def;
    } else {
      l.add(def);
    }
    await _saveNasList(l);
  }

  Future<void> reorderNas(int oldIndex, int newIndex) async {
    final l = List<NasDef>.of(nasList);
    final n = l.removeAt(oldIndex);
    l.insert(newIndex.clamp(0, l.length), n);
    await _saveNasList(l);
  }

  /// Retire le NAS de l'appli et efface ses réglages locaux (adresse, favoris…).
  /// Les identifiants chiffrés sont effacés séparément par l'appelant (plugin natif).
  Future<void> removeNas(String nasId) async {
    await _p.remove('host_$nasId');
    await _p.remove('admin_$nasId');
    await _p.remove('shares_$nasId');
    final favs = favorites.where((f) => f.nasId != nasId).map((f) => jsonEncode(f.toJson())).toList();
    await _p.setStringList('favorites', favs);
    await _saveNasList(nasList.where((n) => n.id != nasId).toList());
  }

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
    return switch (nasDef(nasId).brand) {
      NasBrand.synology => 'https://$h:5001',
      NasBrand.qnap => 'https://$h:443',
      NasBrand.other => '',
    };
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
