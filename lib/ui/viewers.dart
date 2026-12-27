import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';
import 'package:video_player/video_player.dart';

import '../core/errors.dart';
import '../core/format.dart';
import '../services/preview_cache.dart';
import '../services/stream_server.dart';
import 'common.dart';

// ============================ PHOTOS ============================

class ImageViewer extends StatefulWidget {
  const ImageViewer({
    super.key,
    required this.nasId,
    required this.share,
    required this.dir,
    required this.images,
    required this.initialIndex,
  });
  final String nasId;
  final String share;
  final String dir;
  final List<SmbEntry> images;
  final int initialIndex;

  @override
  State<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<ImageViewer> {
  late final PageController _pc = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.images[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${e.name}  (${_index + 1}/${widget.images.length})',
            overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Télécharger',
            icon: const Icon(Icons.download_rounded),
            onPressed: () => startDownload(context,
                nasId: widget.nasId,
                share: widget.share,
                path: joinPath(widget.dir, e.name),
                entry: e),
          ),
        ],
      ),
      body: PageView.builder(
        controller: _pc,
        itemCount: widget.images.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (context, i) => _ImagePage(
          key: ValueKey(widget.images[i].name),
          nasId: widget.nasId,
          share: widget.share,
          path: joinPath(widget.dir, widget.images[i].name),
          entry: widget.images[i],
        ),
      ),
    );
  }
}

class _ImagePage extends StatefulWidget {
  const _ImagePage({
    super.key,
    required this.nasId,
    required this.share,
    required this.path,
    required this.entry,
  });
  final String nasId;
  final String share;
  final String path;
  final SmbEntry entry;

  @override
  State<_ImagePage> createState() => _ImagePageState();
}

class _ImagePageState extends State<_ImagePage> {
  File? _file;
  double _progress = 0;
  Object? _error;
  bool _converted = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> _load() async {
    try {
      var f = await PreviewCache.fetch(
        nasId: widget.nasId,
        share: widget.share,
        path: widget.path,
        size: widget.entry.size,
        modified: widget.entry.modified,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        isCancelled: () => _disposed,
      );
      // HEIC/HEIF : conversion en JPEG par le décodeur du système, plus fiable
      // que le moteur de rendu Flutter selon les versions d'Android.
      final ext = extOf(widget.path);
      if (ext == 'heic' || ext == 'heif' || ext == 'avif') {
        final jpg = await NasSmb.instance.convertToJpeg(f.path);
        if (jpg != null) {
          f = File(jpg);
          _converted = true;
        }
      }
      if (mounted) setState(() => _file = f);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _fallbackConvert() async {
    if (_converted || _file == null) return;
    _converted = true;
    final jpg = await NasSmb.instance.convertToJpeg(_file!.path).catchError((_) => null);
    if (!mounted) return;
    setState(() {
      if (jpg != null) {
        _file = File(jpg);
      } else {
        _error = 'format';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error == 'format'
                ? 'Format d\'image non pris en charge par ce téléphone.'
                : errorMessage(_error!),
            style: const TextStyle(color: Colors.white),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (_file == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(value: _progress > 0 ? _progress : null),
          const SizedBox(height: 12),
          Text('${(_progress * 100).round()} %', style: const TextStyle(color: Colors.white70)),
        ]),
      );
    }
    return InteractiveViewer(
      maxScale: 8,
      child: Center(
        child: Image.file(
          _file!,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stack) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _fallbackConvert());
            return const Center(child: CircularProgressIndicator());
          },
        ),
      ),
    );
  }
}

// ============================ PDF ============================

class PdfViewer extends StatefulWidget {
  const PdfViewer({
    super.key,
    required this.nasId,
    required this.share,
    required this.path,
    required this.entry,
  });
  final String nasId;
  final String share;
  final String path;
  final SmbEntry entry;

  @override
  State<PdfViewer> createState() => _PdfViewerState();
}

class _PdfViewerState extends State<PdfViewer> {
  File? _file;
  int _pages = 0;
  int _current = 0;
  double _progress = 0;
  Object? _error;
  bool _disposed = false;
  final Map<int, Uint8List> _cache = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final f = await PreviewCache.fetch(
        nasId: widget.nasId,
        share: widget.share,
        path: widget.path,
        size: widget.entry.size,
        modified: widget.entry.modified,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        isCancelled: () => _disposed,
      );
      final n = await NasSmb.instance.pdfPageCount(f.path);
      if (mounted) {
        setState(() {
          _file = f;
          _pages = n;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<Uint8List> _render(int page, int width) async {
    final c = _cache[page];
    if (c != null) return c;
    final png = await NasSmb.instance.pdfRenderPage(_file!.path, page, width);
    if (_cache.length > 12) _cache.remove(_cache.keys.first);
    _cache[page] = png;
    return png;
  }

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.sizeOf(context).width *
            MediaQuery.devicePixelRatioOf(context))
        .clamp(400, 2000)
        .toInt();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.entry.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Télécharger',
            icon: const Icon(Icons.download_rounded),
            onPressed: () => startDownload(context,
                nasId: widget.nasId, share: widget.share, path: widget.path, entry: widget.entry),
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error is SmbException ? errorMessage(_error!) : 'Impossible d\'ouvrir ce PDF.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : _file == null
              ? Center(child: CircularProgressIndicator(value: _progress > 0 ? _progress : null))
              : Stack(
                  children: [
                    PageView.builder(
                      itemCount: _pages,
                      onPageChanged: (i) => setState(() => _current = i),
                      itemBuilder: (context, i) => FutureBuilder<Uint8List>(
                        future: _render(i, width),
                        builder: (context, snap) {
                          if (snap.hasError) {
                            return const Center(child: Text('Page illisible.'));
                          }
                          if (!snap.hasData) {
                            return const Center(child: CircularProgressIndicator());
                          }
                          return InteractiveViewer(
                            maxScale: 6,
                            child: Center(child: Image.memory(snap.data!, gaplessPlayback: true)),
                          );
                        },
                      ),
                    ),
                    Positioned(
                      bottom: 16,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Chip(label: Text('Page ${_current + 1} / $_pages')),
                      ),
                    ),
                  ],
                ),
    );
  }
}

// ============================ VIDÉO ============================

class VideoScreen extends StatefulWidget {
  const VideoScreen({
    super.key,
    required this.nasId,
    required this.share,
    required this.path,
    required this.entry,
  });
  final String nasId;
  final String share;
  final String path;
  final SmbEntry entry;

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  VideoPlayerController? _c;
  Uri? _uri;
  String? _error;
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      _uri = await StreamServer.instance.register(
        nasId: widget.nasId,
        share: widget.share,
        path: widget.path,
        size: widget.entry.size,
        name: widget.entry.name,
      );
      final c = VideoPlayerController.networkUrl(_uri!);
      _c = c;
      await c.initialize();
      c.addListener(_onTick);
      await c.play();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Lecture impossible : format non pris en charge par le '
            'lecteur du téléphone, ou NAS injoignable.\nVous pouvez télécharger le fichier.');
      }
    }
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c?.removeListener(_onTick);
    _c?.dispose();
    if (_uri != null) StreamServer.instance.unregister(_uri!);
    super.dispose();
  }

  String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.entry.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Télécharger',
            icon: const Icon(Icons.download_rounded),
            onPressed: () => startDownload(context,
                nasId: widget.nasId, share: widget.share, path: widget.path, entry: widget.entry),
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!,
                    style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
              ),
            )
          : (c == null || !c.value.isInitialized)
              ? const Center(child: CircularProgressIndicator())
              : GestureDetector(
                  onTap: () => setState(() => _showControls = !_showControls),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Center(
                        child: AspectRatio(
                          aspectRatio: c.value.aspectRatio,
                          child: VideoPlayer(c),
                        ),
                      ),
                      if (c.value.isBuffering) const CircularProgressIndicator(),
                      if (_showControls) ...[
                        IconButton.filled(
                          iconSize: 48,
                          onPressed: () => c.value.isPlaying ? c.pause() : c.play(),
                          icon: Icon(c.value.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded),
                        ),
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: 24,
                          child: SafeArea(
                            child: Column(children: [
                              VideoProgressIndicator(c,
                                  allowScrubbing: true,
                                  padding: const EdgeInsets.symmetric(vertical: 12)),
                              Row(children: [
                                Text(_fmt(c.value.position),
                                    style: const TextStyle(color: Colors.white)),
                                const Spacer(),
                                Text(_fmt(c.value.duration),
                                    style: const TextStyle(color: Colors.white)),
                              ]),
                            ]),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
    );
  }
}
