import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/format.dart';
import 'common.dart';

/// Recherche par nom dans un dossier et ses sous-dossiers (parcours en largeur,
/// limité pour rester rapide sur de très grosses arborescences).
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.nasId,
    required this.share,
    required this.root,
    required this.query,
  });
  final String nasId;
  final String share;
  final String root;
  final String query;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _Hit {
  _Hit(this.dir, this.entry);
  final String dir;
  final SmbEntry entry;
}

class _SearchScreenState extends State<SearchScreen> {
  static const _maxFolders = 3000;
  final _hits = <_Hit>[];
  bool _running = true;
  bool _cancelled = false;
  int _scanned = 0;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _run() async {
    final q = widget.query.toLowerCase();
    final queue = <String>[widget.root];
    while (queue.isNotEmpty && !_cancelled && _scanned < _maxFolders) {
      final dir = queue.removeAt(0);
      try {
        final l = await NasSmb.instance.list(widget.nasId, widget.share, dir);
        _scanned++;
        for (final e in l) {
          if (isHiddenName(e.name)) continue;
          if (e.name.toLowerCase().contains(q)) _hits.add(_Hit(dir, e));
          if (e.isDirectory) queue.add(joinPath(dir, e.name));
        }
        if (mounted) setState(() {});
      } catch (_) {
        // Dossier illisible (droits) : on continue.
      }
    }
    if (mounted) setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('« ${widget.query} »'),
        bottom: _running
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4), child: LinearProgressIndicator())
            : null,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _running
                  ? 'Recherche… $_scanned dossiers parcourus, ${_hits.length} résultat(s)'
                  : '${_hits.length} résultat(s) dans $_scanned dossiers'
                      '${_scanned >= _maxFolders ? ' (limite atteinte)' : ''}',
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _hits.length,
              itemBuilder: (context, i) {
                final h = _hits[i];
                return ListTile(
                  leading: Icon(iconFor(h.entry.name, h.entry.isDirectory)),
                  title: Text(h.entry.name),
                  subtitle: Text('/${h.dir}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => openEntry(context,
                      nasId: widget.nasId, share: widget.share, dir: h.dir, entry: h.entry),
                  onLongPress: () => showEntryActions(context,
                      nasId: widget.nasId, share: widget.share, dir: h.dir, entry: h.entry),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
