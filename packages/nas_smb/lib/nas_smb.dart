/// Interface Dart commune pour l'accès SMB 2/3.
///
/// Android : implémentation native avec smbj (+ BouncyCastle).
/// iOS     : implémentation native avec AMSMB2 (libsmb2).
///
/// Les identifiants sont stockés côté natif (Android Keystore / Trousseau iOS)
/// et ne repassent jamais par Dart après l'enregistrement, sauf pour
/// pré-remplir le formulaire de réglages.
library;

import 'package:flutter/services.dart';

/// Codes d'erreur normalisés renvoyés par les deux implémentations natives.
class SmbErrorCode {
  static const unreachable = 'UNREACHABLE';
  static const authFailed = 'AUTH_FAILED';
  static const accessDenied = 'ACCESS_DENIED';
  static const noSpace = 'NO_SPACE';
  static const notFound = 'NOT_FOUND';
  static const exists = 'EXISTS';
  static const cancelled = 'CANCELLED';
  static const noCredentials = 'NO_CREDENTIALS';
  static const sizeMismatch = 'SIZE_MISMATCH';
  static const unsupported = 'UNSUPPORTED';
  static const unknown = 'UNKNOWN';
}

class SmbException implements Exception {
  SmbException(this.code, [this.detail]);
  final String code;
  final String? detail;

  static SmbException from(Object e) {
    if (e is SmbException) return e;
    if (e is PlatformException) return SmbException(e.code, e.message);
    return SmbException(SmbErrorCode.unknown, e.toString());
  }

  @override
  String toString() => 'SmbException($code${detail == null ? '' : ': $detail'})';
}

class SmbEntry {
  SmbEntry({
    required this.name,
    required this.isDirectory,
    required this.size,
    required this.modified,
  });

  final String name;
  final bool isDirectory;
  final int size;
  final DateTime? modified;

  factory SmbEntry.fromMap(Map<Object?, Object?> m) => SmbEntry(
        name: m['name'] as String,
        isDirectory: m['isDir'] as bool,
        size: (m['size'] as num?)?.toInt() ?? 0,
        modified: m['modified'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((m['modified'] as num).toInt()),
      );
}

class SmbCredentials {
  SmbCredentials({
    required this.host,
    required this.username,
    required this.password,
    this.domain = '',
  });
  final String host;
  final String username;
  final String password;
  final String domain;

  Map<String, Object?> toMap() =>
      {'host': host, 'username': username, 'password': password, 'domain': domain};
}

/// État d'un envoi géré nativement (WorkManager sur Android).
class NativeUpload {
  NativeUpload(this.map);
  final Map<Object?, Object?> map;
  String get id => map['id'] as String;
  String get nasId => map['nasId'] as String;
  String get share => map['share'] as String;
  String get dir => map['dir'] as String;
  String get name => map['name'] as String;
  int get total => (map['total'] as num).toInt();
  int get done => (map['done'] as num?)?.toInt() ?? 0;

  /// queued | running | succeeded | failed | cancelled
  String get state => map['state'] as String;
  String? get error => map['error'] as String?;
}

class NasSmb {
  NasSmb._();
  static final NasSmb instance = NasSmb._();

  static const _ch = MethodChannel('fr.mesnas/smb');

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _ch.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw SmbException(e.code, e.message);
    }
  }

  // ---------- Identifiants (Keystore / Trousseau) ----------

  Future<void> saveCredentials(String nasId, SmbCredentials c) =>
      _call('saveCredentials', {'nasId': nasId, ...c.toMap()});

  Future<SmbCredentials?> loadCredentials(String nasId) async {
    final m = await _call<Map<Object?, Object?>>('loadCredentials', {'nasId': nasId});
    if (m == null) return null;
    return SmbCredentials(
      host: m['host'] as String,
      username: m['username'] as String,
      password: m['password'] as String,
      domain: (m['domain'] as String?) ?? '',
    );
  }

  Future<void> deleteCredentials(String nasId) =>
      _call('deleteCredentials', {'nasId': nasId});

  // ---------- Connexion ----------

  /// Ouvre (ou vérifie) la session SMB. Lève [SmbException] si échec.
  Future<void> connect(String nasId) => _call('connect', {'nasId': nasId});

  /// Ferme toutes les sessions (appelé après un changement de réseau).
  Future<void> resetConnections() => _call('resetConnections');

  // ---------- Navigation ----------

  Future<List<String>> listShares(String nasId) async {
    final l = await _call<List<Object?>>('listShares', {'nasId': nasId});
    return (l ?? const []).cast<String>();
  }

  Future<List<SmbEntry>> list(String nasId, String share, String path) async {
    final l = await _call<List<Object?>>(
        'list', {'nasId': nasId, 'share': share, 'path': path});
    return (l ?? const [])
        .map((e) => SmbEntry.fromMap(e as Map<Object?, Object?>))
        .toList();
  }

  /// Renvoie null si l'élément n'existe pas.
  Future<SmbEntry?> stat(String nasId, String share, String path) async {
    final m = await _call<Map<Object?, Object?>>(
        'stat', {'nasId': nasId, 'share': share, 'path': path});
    return m == null ? null : SmbEntry.fromMap(m);
  }

  Future<void> mkdir(String nasId, String share, String path) =>
      _call('mkdir', {'nasId': nasId, 'share': share, 'path': path});

  /// Espace libre du partage en octets (-1 si inconnu).
  Future<int> freeSpace(String nasId, String share) async =>
      (await _call<num>('freeSpace', {'nasId': nasId, 'share': share}))?.toInt() ?? -1;

  // ---------- Lecture par blocs (aperçu, téléchargement, streaming) ----------

  Future<int> openRead(String nasId, String share, String path) async =>
      (await _call<num>('openRead', {'nasId': nasId, 'share': share, 'path': path}))!
          .toInt();

  Future<Uint8List> read(int handle, int offset, int length) async =>
      (await _call<Uint8List>(
          'read', {'handle': handle, 'offset': offset, 'length': length}))!;

  Future<void> closeRead(int handle) => _call('closeRead', {'handle': handle});

  // ---------- Écriture par blocs (envoi piloté par Dart, utilisé sur iOS) ----------

  /// Écrit [data] à [offset] (crée le fichier si besoin, ne tronque jamais).
  Future<void> writeAt(
          String nasId, String share, String path, int offset, Uint8List data) =>
      _call('writeAt', {
        'nasId': nasId,
        'share': share,
        'path': path,
        'offset': offset,
        'data': data,
      });

  /// Renomme [from] en [to]. Si [replace] est faux et que [to] existe :
  /// erreur [SmbErrorCode.exists].
  Future<void> rename(String nasId, String share, String from, String to,
          {required bool replace}) =>
      _call('rename', {
        'nasId': nasId,
        'share': share,
        'from': from,
        'to': to,
        'replace': replace,
      });

  /// Supprime un fichier ou un dossier (et son contenu). À n'appeler qu'après
  /// confirmation explicite de l'utilisateur. Sur Synology/QNAP, l'élément va
  /// dans la corbeille réseau du dossier partagé si elle est activée.
  Future<void> delete(String nasId, String share, String path, {required bool isDir}) =>
      _call('delete', {'nasId': nasId, 'share': share, 'path': path, 'isDir': isDir});

  /// Ouvre une adresse https dans le navigateur.
  Future<bool> openUrl(String url) async => (await _call<bool>('openUrl', {'url': url})) ?? false;

  /// Supprime uniquement un fichier temporaire d'envoi (*.mesnas-part).
  /// Le natif refuse tout autre nom.
  Future<void> removeTempFile(String nasId, String share, String path) =>
      _call('removeTempFile', {'nasId': nasId, 'share': share, 'path': path});

  // ---------- Envois en arrière-plan natifs (Android : WorkManager) ----------

  Future<void> enqueueUpload({
    required String id,
    required String nasId,
    required String share,
    required String dir,
    required String name,
    required String localPath,
    required int total,
    required bool replace,
  }) =>
      _call('enqueueUpload', {
        'id': id,
        'nasId': nasId,
        'share': share,
        'dir': dir,
        'name': name,
        'localPath': localPath,
        'total': total,
        'replace': replace,
      });

  Future<List<NativeUpload>> listUploads() async {
    final l = await _call<List<Object?>>('listUploads');
    return (l ?? const [])
        .map((e) => NativeUpload(e as Map<Object?, Object?>))
        .toList();
  }

  Future<void> cancelUpload(String id) => _call('cancelUpload', {'id': id});

  /// Relance un envoi échoué ; il reprend là où il s'était arrêté.
  Future<void> retryUpload(String id, {bool? replace, String? newName}) =>
      _call('retryUpload', {'id': id, 'replace': replace, 'newName': newName});

  Future<void> clearFinishedUploads() => _call('clearFinishedUploads');

  // ---------- Utilitaires plateforme ----------

  /// Copie un fichier local dans les Téléchargements publics (Android) ou
  /// dans Documents/Téléchargements visible dans l'app Fichiers (iOS).
  /// Renvoie l'emplacement lisible par l'utilisateur.
  Future<String> saveToDownloads(String localPath, String name) async =>
      (await _call<String>('saveToDownloads', {'localPath': localPath, 'name': name}))!;

  /// Convertit une image (HEIC…) en JPEG avec le décodeur du système.
  Future<String?> convertToJpeg(String localPath) =>
      _call<String>('convertToJpeg', {'localPath': localPath});

  Future<int> pdfPageCount(String localPath) async =>
      (await _call<num>('pdfPageCount', {'localPath': localPath}))!.toInt();

  /// Rendu PNG d'une page PDF à la largeur [width] (pixels).
  Future<Uint8List> pdfRenderPage(String localPath, int page, int width) async =>
      (await _call<Uint8List>(
          'pdfRenderPage', {'localPath': localPath, 'page': page, 'width': width}))!;

  /// Ouvre l'interface d'administration du NAS (écran web natif).
  /// Un certificat auto-signé n'est proposé à l'acceptation que pour [allowedHost].
  Future<void> openAdmin({
    required String url,
    required String allowedHost,
    required String title,
  }) =>
      _call('openAdmin', {'url': url, 'allowedHost': allowedHost, 'title': title});

  /// Ouvre l'application Tailscale si possible. Renvoie false sinon.
  Future<bool> openTailscale() async => (await _call<bool>('openTailscale')) ?? false;

  /// iOS : demande du temps d'exécution en arrière-plan (~30 s). No-op Android.
  Future<void> beginBackgroundTask() => _call('beginBackgroundTask');
  Future<void> endBackgroundTask() => _call('endBackgroundTask');

  /// Android : appelé quand des fichiers arrivent via « Partager » alors que
  /// l'appli est déjà ouverte.
  void setOnSharedFiles(void Function() callback) {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'onSharedFiles') callback();
      return null;
    });
  }

  /// Android : fichiers reçus via « Partager » (déjà copiés en local).
  Future<List<Map<Object?, Object?>>> takeSharedFiles() async {
    final l = await _call<List<Object?>>('takeSharedFiles');
    return (l ?? const []).cast<Map<Object?, Object?>>();
  }

  /// Android 13+ : demande la permission de notification.
  Future<void> requestNotificationPermission() =>
      _call('requestNotificationPermission');
}
