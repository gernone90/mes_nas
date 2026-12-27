import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:nas_smb/nas_smb.dart';
import 'package:path_provider/path_provider.dart';

import '../core/format.dart';
import '../core/store.dart';
import 'local_files.dart';

enum TState { queued, running, succeeded, failed, cancelled }

TState _parseState(String s) =>
    TState.values.firstWhere((e) => e.name == s, orElse: () => TState.failed);

class TransferItem {
  TransferItem({
    required this.id,
    required this.upload,
    required this.nasId,
    required this.share,
    required this.dir,
    required this.name,
    required this.total,
    this.done = 0,
    this.state = TState.queued,
    this.error,
    this.localPath,
    this.remotePath,
    this.replace = false,
  });

  final String id;
  final bool upload;
  final String nasId;
  final String share;
  final String dir; // dossier distant (envoi) ou dossier parent (téléchargement)
  String name;
  int total;
  int done;
  TState state;
  String? error;
  String? localPath; // envoi : fichier local à envoyer
  String? remotePath; // téléchargement : chemin distant
  bool replace;
  String? savedTo; // téléchargement : emplacement final

  bool get active => state == TState.queued || state == TState.running;
  double get progress => total <= 0 ? 0 : (done / total).clamp(0, 1).toDouble();

  Map<String, Object?> toJson() => {
        'id': id,
        'nasId': nasId,
        'share': share,
        'dir': dir,
        'name': name,
        'total': total,
        'done': done,
        'state': state.name,
        'error': error,
        'localPath': localPath,
        'replace': replace,
      };

  factory TransferItem.fromJson(Map<String, dynamic> j) => TransferItem(
        id: j['id'] as String,
        upload: true,
        nasId: j['nasId'] as String,
        share: j['share'] as String,
        dir: j['dir'] as String,
        name: j['name'] as String,
        total: (j['total'] as num).toInt(),
        done: (j['done'] as num?)?.toInt() ?? 0,
        state: _parseState(j['state'] as String),
        error: j['error'] as String?,
        localPath: j['localPath'] as String?,
        replace: j['replace'] as bool? ?? false,
      );
}

/// Gestion des transferts.
/// - Téléchargements : pilotés en Dart (lecture SMB par blocs), avec reprise.
/// - Envois Android : WorkManager natif (notification, survit à l'appli).
/// - Envois iOS : pilotés en Dart (écriture SMB par blocs), reprise au retour
///   dans l'appli si iOS a suspendu l'envoi en arrière-plan.
class Transfers extends ChangeNotifier {
  Transfers._();
  static final Transfers instance = Transfers._();

  static const _chunk = 1024 * 1024;
  static const _iosKey = 'ios_uploads';

  final List<TransferItem> downloads = [];
  List<TransferItem> uploads = [];
  final Set<String> _cancelRequested = {};
  final _completed = StreamController<String>.broadcast();
  Timer? _poll;
  bool _iosRunning = false;

  /// Émet "nasId|share|dir" quand un envoi se termine dans ce dossier.
  Stream<String> get completedDirs => _completed.stream;

  bool get hasActive => downloads.any((d) => d.active) || uploads.any((u) => u.active);
  int get activeCount =>
      downloads.where((d) => d.active).length + uploads.where((u) => u.active).length;

  Future<void> init() async {
    if (Platform.isAndroid) {
      await _refreshAndroid();
      if (uploads.any((u) => u.active)) _startPolling();
    } else {
      _loadIos();
      resumeInterrupted();
    }
  }

  /// Appelé au retour au premier plan.
  void resumeInterrupted() {
    if (Platform.isAndroid) {
      _refreshAndroid().then((_) {
        if (uploads.any((u) => u.active)) _startPolling();
      });
      return;
    }
    var changed = false;
    for (final u in uploads) {
      if (u.state == TState.running) {
        u.state = TState.queued;
        changed = true;
      }
    }
    if (changed) _saveIos();
    _runIosQueue();
  }

  // ======================= ENVOIS =======================

  Future<void> enqueueUpload({
    required String nasId,
    required String share,
    required String dir,
    required LocalFile file,
    required String name,
    required bool replace,
  }) async {
    final id = randomId();
    if (Platform.isAndroid) {
      await NasSmb.instance.enqueueUpload(
        id: id,
        nasId: nasId,
        share: share,
        dir: dir,
        name: name,
        localPath: file.path,
        total: file.size,
        replace: replace,
      );
      await _refreshAndroid();
      _startPolling();
    } else {
      uploads.add(TransferItem(
        id: id,
        upload: true,
        nasId: nasId,
        share: share,
        dir: dir,
        name: name,
        total: file.size,
        localPath: file.path,
        replace: replace,
      ));
      _saveIos();
      notifyListeners();
      _runIosQueue();
    }
  }

  Future<void> cancelUpload(TransferItem t) async {
    if (Platform.isAndroid) {
      await NasSmb.instance.cancelUpload(t.id);
      await _refreshAndroid();
      return;
    }
    if (t.state == TState.running) {
      _cancelRequested.add(t.id); // la boucle d'envoi s'arrêtera et nettoiera
    } else {
      t.state = TState.cancelled;
      _saveIos();
      notifyListeners();
      unawaited(_cleanupIos(t));
    }
  }

  /// Reprise après échec. [newName] / [replace] : réponse à un conflit de nom.
  Future<void> retryUpload(TransferItem t, {bool? replace, String? newName}) async {
    if (Platform.isAndroid) {
      await NasSmb.instance.retryUpload(t.id, replace: replace, newName: newName);
      await _refreshAndroid();
      _startPolling();
      return;
    }
    if (replace != null) t.replace = replace;
    if (newName != null) t.name = newName;
    t.state = TState.queued;
    t.error = null;
    _saveIos();
    notifyListeners();
    _runIosQueue();
  }

  // ----- Android : état lu depuis WorkManager -----

  void _startPolling() {
    _poll ??= Timer.periodic(const Duration(milliseconds: 1000), (_) async {
      await _refreshAndroid();
      if (!uploads.any((u) => u.active)) {
        _poll?.cancel();
        _poll = null;
      }
    });
  }

  Future<void> _refreshAndroid() async {
    try {
      final before = {for (final u in uploads) u.id: u.state};
      final list = await NasSmb.instance.listUploads();
      uploads = list
          .map((n) => TransferItem(
                id: n.id,
                upload: true,
                nasId: n.nasId,
                share: n.share,
                dir: n.dir,
                name: n.name,
                total: n.total,
                done: n.done,
                state: _parseState(n.state),
                error: n.error,
              ))
          .toList();
      for (final u in uploads) {
        final prev = before[u.id];
        if (u.state == TState.succeeded && prev != null && prev != TState.succeeded) {
          _completed.add('${u.nasId}|${u.share}|${u.dir}');
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  // ----- iOS : envoi piloté en Dart -----

  void _loadIos() {
    final raw = Store.instance.prefs.getString(_iosKey);
    if (raw == null) return;
    uploads = (jsonDecode(raw) as List)
        .map((e) => TransferItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  void _saveIos() {
    Store.instance.prefs
        .setString(_iosKey, jsonEncode(uploads.map((u) => u.toJson()).toList()));
  }

  String _tempPath(TransferItem t) => joinPath(t.dir, '.${t.id}.mesnas-part');

  Future<void> _runIosQueue() async {
    if (_iosRunning) return;
    _iosRunning = true;
    await NasSmb.instance.beginBackgroundTask().catchError((_) {});
    try {
      while (true) {
        final next = uploads.where((u) => u.state == TState.queued).firstOrNull;
        if (next == null) break;
        await _uploadIos(next);
      }
    } finally {
      _iosRunning = false;
      await NasSmb.instance.endBackgroundTask().catchError((_) {});
    }
  }

  Future<void> _uploadIos(TransferItem t) async {
    final smb = NasSmb.instance;
    t.state = TState.running;
    t.error = null;
    _saveIos();
    notifyListeners();

    for (var attempt = 0;; attempt++) {
      try {
        final local = File(t.localPath!);
        if (!await local.exists()) throw SmbException(SmbErrorCode.notFound);
        final total = await local.length();
        t.total = total;
        final finalPath = joinPath(t.dir, t.name);
        final temp = _tempPath(t);

        if (!t.replace && await smb.stat(t.nasId, t.share, finalPath) != null) {
          throw SmbException(SmbErrorCode.exists);
        }
        final existing = await smb.stat(t.nasId, t.share, temp);
        var offset = existing?.size ?? 0;
        if (offset > total) {
          await smb.removeTempFile(t.nasId, t.share, temp);
          offset = 0;
        }
        final free = await smb.freeSpace(t.nasId, t.share);
        if (free >= 0 && free < total - offset) throw SmbException(SmbErrorCode.noSpace);

        final raf = await local.open();
        try {
          await raf.setPosition(offset);
          var pos = offset;
          while (pos < total) {
            if (_cancelRequested.contains(t.id)) throw SmbException(SmbErrorCode.cancelled);
            final data = await raf.read(min(_chunk, total - pos));
            if (data.isEmpty) break;
            await smb.writeAt(t.nasId, t.share, temp, pos, data);
            pos += data.length;
            t.done = pos;
            notifyListeners();
          }
        } finally {
          await raf.close();
        }

        final st = await smb.stat(t.nasId, t.share, temp);
        if (st == null || st.size != total) throw SmbException(SmbErrorCode.sizeMismatch);
        await smb.rename(t.nasId, t.share, temp, finalPath, replace: t.replace);

        t.state = TState.succeeded;
        t.done = total;
        await deleteStaged(t.localPath!);
        _completed.add('${t.nasId}|${t.share}|${t.dir}');
        break;
      } catch (e) {
        final code = SmbException.from(e).code;
        if (code == SmbErrorCode.cancelled) {
          _cancelRequested.remove(t.id);
          t.state = TState.cancelled;
          await _cleanupIos(t);
          break;
        }
        if (code == SmbErrorCode.unreachable && attempt < 4) {
          await Future<void>.delayed(Duration(seconds: 2 + attempt * 3));
          await smb.resetConnections().catchError((_) {});
          continue;
        }
        t.state = TState.failed;
        t.error = code;
        break;
      }
    }
    _saveIos();
    notifyListeners();
  }

  Future<void> _cleanupIos(TransferItem t) async {
    try {
      await NasSmb.instance.removeTempFile(t.nasId, t.share, _tempPath(t));
    } catch (_) {}
    if (t.localPath != null) await deleteStaged(t.localPath!);
  }

  // ======================= TÉLÉCHARGEMENTS =======================

  Future<void> startDownload({
    required String nasId,
    required String share,
    required String path,
    required String name,
    required int size,
  }) async {
    final t = TransferItem(
      id: randomId(),
      upload: false,
      nasId: nasId,
      share: share,
      dir: parentPath(path),
      name: name,
      total: size,
      remotePath: path,
    );
    downloads.insert(0, t);
    notifyListeners();
    await _runDownload(t);
  }

  Future<void> cancelDownload(TransferItem t) async {
    if (t.state == TState.running) {
      _cancelRequested.add(t.id);
    } else {
      t.state = TState.cancelled;
      notifyListeners();
    }
  }

  Future<void> retryDownload(TransferItem t) => _runDownload(t);

  Future<File> _dlTemp(TransferItem t) async {
    final d = Directory('${(await getTemporaryDirectory()).path}/downloads');
    await d.create(recursive: true);
    return File('${d.path}/${t.id}.part');
  }

  Future<void> _runDownload(TransferItem t) async {
    final smb = NasSmb.instance;
    t.state = TState.running;
    t.error = null;
    notifyListeners();
    final tmp = await _dlTemp(t);
    int? handle;
    try {
      var offset = await tmp.exists() ? await tmp.length() : 0; // reprise
      if (offset > t.total) {
        await tmp.delete();
        offset = 0;
      }
      handle = await smb.openRead(t.nasId, t.share, t.remotePath!);
      final raf = await tmp.open(mode: FileMode.append);
      try {
        var pos = offset;
        while (pos < t.total) {
          if (_cancelRequested.contains(t.id)) throw SmbException(SmbErrorCode.cancelled);
          final data = await smb.read(handle, pos, min(_chunk, t.total - pos));
          if (data.isEmpty) break;
          await raf.writeFrom(data);
          pos += data.length;
          t.done = pos;
          notifyListeners();
        }
      } finally {
        await raf.close();
      }
      if (await tmp.length() != t.total) throw SmbException(SmbErrorCode.sizeMismatch);
      t.savedTo = await smb.saveToDownloads(tmp.path, t.name);
      await tmp.delete();
      t.state = TState.succeeded;
    } catch (e) {
      final code = SmbException.from(e).code;
      if (code == SmbErrorCode.cancelled) {
        _cancelRequested.remove(t.id);
        t.state = TState.cancelled;
        try {
          await tmp.delete();
        } catch (_) {}
      } else {
        t.state = TState.failed;
        t.error = code;
      }
    } finally {
      if (handle != null) unawaited(smb.closeRead(handle).catchError((_) {}));
    }
    notifyListeners();
  }

  // ======================= DIVERS =======================

  Future<void> clearFinished() async {
    downloads.removeWhere((d) => !d.active && d.state != TState.failed);
    if (Platform.isAndroid) {
      await NasSmb.instance.clearFinishedUploads();
      await _refreshAndroid();
    } else {
      uploads.removeWhere((u) => u.state == TState.succeeded || u.state == TState.cancelled);
      _saveIos();
    }
    notifyListeners();
  }
}
