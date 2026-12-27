import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:nas_smb/nas_smb.dart';
import 'package:path_provider/path_provider.dart';

import '../core/format.dart';
import '../core/store.dart';
import 'preview_cache.dart';

/// Miniatures pour l'affichage en grille.
/// 1. Miniature déjà calculée par le Synology (dossier caché @eaDir) : légère,
///    utilisée en Wi-Fi comme en 4G/5G.
/// 2. Sinon, photo ≤ 12 Mo téléchargée en entier, uniquement en Wi-Fi/Ethernet
///    (choix de l'utilisateur : ne pas consommer les données mobiles).
class Thumbnails {
  Thumbnails._();
  static final Thumbnails instance = Thumbnails._();

  static const _maxParallel = 3;
  static const _maxFallbackSize = 12 * 1024 * 1024;

  final Map<String, File?> _mem = {};
  int _active = 0;
  final _waiters = <Completer<void>>[];

  Future<void> _acquire() async {
    if (_active < _maxParallel) {
      _active++;
      return;
    }
    final c = Completer<void>();
    _waiters.add(c);
    await c.future;
  }

  void _release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
    } else {
      _active--;
    }
  }

  Future<Directory> _dir() async {
    final d = Directory('${(await getTemporaryDirectory()).path}/thumbs');
    await d.create(recursive: true);
    return d;
  }

  String _fileKey(String k) {
    final b = base64Url.encode(utf8.encode(k)).replaceAll('=', '');
    return b.length > 90 ? b.substring(b.length - 90) : b;
  }

  Future<File?> get({
    required String nasId,
    required String share,
    required String dir,
    required SmbEntry entry,
    bool Function()? isCancelled,
  }) async {
    final key =
        '$nasId|$share|${joinPath(dir, entry.name)}|${entry.size}|${entry.modified?.millisecondsSinceEpoch}';
    if (_mem.containsKey(key)) return _mem[key];

    final cached = File('${(await _dir()).path}/${_fileKey(key)}.jpg');
    if (await cached.exists() && await cached.length() > 0) return _mem[key] = cached;

    await _acquire();
    try {
      if (isCancelled?.call() ?? false) return null;
      var f = nasDef(nasId).brand == NasBrand.synology
          ? await _synologyThumb(nasId, share, dir, entry, cached)
          : null;
      f ??= await _fallback(nasId, share, dir, entry, cached, isCancelled);
      // On ne mémorise "pas de miniature" que si ce n'est pas lié au réseau mobile.
      if (f != null || !(await _onMobileOnly())) _mem[key] = f;
      return f;
    } catch (_) {
      return null;
    } finally {
      _release();
    }
  }

  Future<File?> _synologyThumb(
      String nasId, String share, String dir, SmbEntry e, File out) async {
    final smb = NasSmb.instance;
    final candidates = isVideo(e.name)
        ? ['SYNOPHOTO_THUMB_M.jpg', 'SYNOVIDEO_VIDEO_SCREENSHOT.jpg']
        : ['SYNOPHOTO_THUMB_SM.jpg', 'SYNOPHOTO_THUMB_M.jpg'];
    for (final c in candidates) {
      final path = joinPath(joinPath(dir, '@eaDir'), '${e.name}/$c');
      SmbEntry? st;
      try {
        st = await smb.stat(nasId, share, path);
      } catch (_) {
        return null; // dossier @eaDir illisible : inutile d'insister
      }
      if (st == null || st.isDirectory || st.size <= 0 || st.size > 3 * 1024 * 1024) continue;
      final h = await smb.openRead(nasId, share, path);
      try {
        final raf = await out.open(mode: FileMode.write);
        try {
          var pos = 0;
          while (pos < st.size) {
            final d = await smb.read(h, pos, min(512 * 1024, st.size - pos));
            if (d.isEmpty) break;
            await raf.writeFrom(d);
            pos += d.length;
          }
        } finally {
          await raf.close();
        }
      } finally {
        await smb.closeRead(h).catchError((_) {});
      }
      return out;
    }
    return null;
  }

  Future<bool> _onMobileOnly() async {
    final r = await Connectivity().checkConnectivity();
    return !r.contains(ConnectivityResult.wifi) && !r.contains(ConnectivityResult.ethernet);
  }

  Future<File?> _fallback(String nasId, String share, String dir, SmbEntry e, File out,
      bool Function()? isCancelled) async {
    if (!isImage(e.name) || e.size <= 0 || e.size > _maxFallbackSize) return null;
    final mode = Store.instance.thumbMode; // 0 Wi-Fi, 1 toujours, 2 jamais
    if (mode == 2) return null;
    if (mode == 0 && await _onMobileOnly()) return null;
    final f = await PreviewCache.fetch(
      nasId: nasId,
      share: share,
      path: joinPath(dir, e.name),
      size: e.size,
      modified: e.modified,
      isCancelled: isCancelled,
    );
    final ext = extOf(e.name);
    if (ext == 'heic' || ext == 'heif' || ext == 'avif') {
      final jpg = await NasSmb.instance.convertToJpeg(f.path);
      if (jpg == null) return null;
      return File(jpg).copy(out.path);
    }
    return f;
  }
}
