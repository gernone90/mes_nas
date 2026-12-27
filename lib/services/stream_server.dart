import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:nas_smb/nas_smb.dart';

import '../core/format.dart';

class _Source {
  _Source(this.nasId, this.share, this.path, this.size, this.name);
  final String nasId;
  final String share;
  final String path;
  final int size;
  final String name;
}

/// Petit serveur HTTP local (127.0.0.1 uniquement) qui relaie des lectures SMB
/// par plages d'octets : le lecteur vidéo du système (ExoPlayer / AVPlayer)
/// lit ainsi en streaming, sans téléchargement complet du fichier.
class StreamServer {
  StreamServer._();
  static final StreamServer instance = StreamServer._();

  HttpServer? _server;
  final Map<String, _Source> _sources = {};
  final _rnd = Random.secure();

  Future<Uri> register({
    required String nasId,
    required String share,
    required String path,
    required int size,
    required String name,
  }) async {
    await _ensureStarted();
    final token = List.generate(16, (_) => _rnd.nextInt(16).toRadixString(16)).join();
    _sources[token] = _Source(nasId, share, path, size, name);
    // L'extension dans l'URL aide AVPlayer à reconnaître le format.
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _server!.port,
      pathSegments: ['s', token, name],
    );
  }

  void unregister(Uri uri) {
    if (uri.pathSegments.length >= 2) _sources.remove(uri.pathSegments[1]);
  }

  Future<void> _ensureStarted() async {
    if (_server != null) return;
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.autoCompress = false;
    _server = s;
    s.listen(_handle, onError: (_) {});
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final seg = req.uri.pathSegments;
    final src = seg.length >= 2 ? _sources[seg[1]] : null;
    if (src == null) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }

    var start = 0;
    var end = src.size - 1;
    var partial = false;
    final range = req.headers.value(HttpHeaders.rangeHeader);
    if (range != null) {
      final m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
      if (m != null) {
        partial = true;
        final a = m.group(1)!, b = m.group(2)!;
        if (a.isEmpty && b.isNotEmpty) {
          start = max(0, src.size - int.parse(b));
        } else {
          start = int.parse(a.isEmpty ? '0' : a);
          if (b.isNotEmpty) end = min(int.parse(b), src.size - 1);
        }
      }
    }
    if (start > end || start >= src.size) {
      res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${src.size}');
      await res.close();
      return;
    }

    final length = end - start + 1;
    res.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
    res.headers
      ..contentType = ContentType.parse(mimeFor(src.name))
      ..contentLength = length
      ..set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (partial) {
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${src.size}');
    }
    if (req.method == 'HEAD') {
      await res.close();
      return;
    }

    int? handle;
    try {
      handle = await NasSmb.instance.openRead(src.nasId, src.share, src.path);
      var pos = start;
      const chunk = 512 * 1024;
      while (pos <= end) {
        final n = min(chunk, end - pos + 1);
        final data = await NasSmb.instance.read(handle, pos, n);
        if (data.isEmpty) break;
        res.add(data);
        await res.flush(); // contre-pression : on n'avance que si le lecteur consomme
        pos += data.length;
      }
    } catch (_) {
      // Lecteur fermé ou coupure : on arrête simplement d'envoyer.
    } finally {
      if (handle != null) {
        unawaited(NasSmb.instance.closeRead(handle).catchError((_) {}));
      }
      try {
        await res.close();
      } catch (_) {}
    }
  }
}
