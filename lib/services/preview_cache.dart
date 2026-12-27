import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:nas_smb/nas_smb.dart';
import 'package:path_provider/path_provider.dart';

import '../core/format.dart';

/// Récupère un fichier distant dans le cache local (pour l'aperçu photo/PDF).
/// Le cache est vidé par le système quand l'espace manque.
class PreviewCache {
  static Future<File> fetch({
    required String nasId,
    required String share,
    required String path,
    required int size,
    DateTime? modified,
    void Function(double)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/preview');
    await dir.create(recursive: true);
    final key = base64Url
        .encode(utf8.encode('$nasId|$share|$path|$size|${modified?.millisecondsSinceEpoch}'))
        .replaceAll('=', '');
    final shortKey = key.length > 80 ? key.substring(key.length - 80) : key;
    final ext = extOf(path);
    final file = File('${dir.path}/$shortKey${ext.isEmpty ? '' : '.$ext'}');
    if (await file.exists() && await file.length() == size) return file;

    final tmp = File('${file.path}.part');
    final smb = NasSmb.instance;
    final h = await smb.openRead(nasId, share, path);
    final raf = await tmp.open(mode: FileMode.write);
    try {
      var pos = 0;
      const chunk = 1024 * 1024;
      while (pos < size) {
        if (isCancelled?.call() ?? false) throw SmbException(SmbErrorCode.cancelled);
        final data = await smb.read(h, pos, min(chunk, size - pos));
        if (data.isEmpty) break;
        await raf.writeFrom(data);
        pos += data.length;
        onProgress?.call(size == 0 ? 1 : pos / size);
      }
    } finally {
      await raf.close();
      await smb.closeRead(h).catchError((_) {});
    }
    return tmp.rename(file.path);
  }
}
