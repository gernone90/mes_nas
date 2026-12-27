import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/errors.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../services/local_files.dart';
import '../services/nas_status.dart';
import '../services/shared_inbox.dart';
import '../services/transfers.dart';
import 'common.dart';
import 'search_screen.dart';
import 'theme.dart';
import 'upload_flow.dart';
import 'widgets.dart';

/// Navigation : liste des partages ([share] == null) ou contenu d'un dossier.
/// En [pickMode], sert à choisir la destination des fichiers reçus via « Partager ».
class BrowserScreen extends StatefulWidget {
  const BrowserScreen({
    super.key,
    required this.nasId,
    required this.share,
    required this.path,
    this.pickMode = false,
  });

  final String nasId;
  final String? share;
  final String path;
  final bool pickMode;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  List<SmbEntry>? _entries;
  List<String>? _shares;
  Object? _error;
  bool _loading = true;
  bool _searching = false;
  final _query = TextEditingController();
  StreamSubscription<String>? _sub;

  bool get _isShareList => widget.share == null;
  String get _title {
    if (_isShareList) return nasDef(widget.nasId).label;
    if (widget.path.isEmpty) return widget.share!;
    return widget.path.split('/').last;
  }

  @override
  void initState() {
    super.initState();
    _load();
    _sub = Transfers.instance.completedDirs.listen((key) {
      if (key == '${widget.nasId}|${widget.share}|${widget.path}') _load(quiet: true);
    });
    Store.instance.addListener(_onStore);
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    _query.dispose();
    Store.instance.removeListener(_onStore);
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      if (_isShareList) {
        List<String> auto = [];
        Object? enumError;
        try {
          auto = await NasSmb.instance.listShares(widget.nasId);
        } catch (e) {
          // Si l'énumération échoue pour une raison autre que réseau/identifiants,
          // on se rabat sur les partages saisis à la main.
          final code = errorCodeOf(e);
          if (code == SmbErrorCode.unreachable ||
              code == SmbErrorCode.authFailed ||
              code == SmbErrorCode.noCredentials) {
            rethrow;
          }
          enumError = e;
        }
        final all = {...auto, ...Store.instance.manualShares(widget.nasId)}.toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        _shares = all;
        _error = all.isEmpty ? enumError : null;
      } else {
        final l = await NasSmb.instance.list(widget.nasId, widget.share!, widget.path);
        _entries = l
            .where((e) => !e.name.endsWith('.mesnas-part') &&
                (Store.instance.showHidden || !isHiddenName(e.name)))
            .toList();
        _error = null;
      }
    } catch (e) {
      _error = e;
      if (errorCodeOf(e) == SmbErrorCode.unreachable) {
        NasStatus.instance.markOffline(widget.nasId);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<SmbEntry> get _sorted {
    final store = Store.instance;
    final q = _query.text.trim().toLowerCase();
    final l = (_entries ?? const <SmbEntry>[])
        .where((e) => q.isEmpty || e.name.toLowerCase().contains(q))
        .toList();
    int cmp(SmbEntry a, SmbEntry b) {
      final r = switch (store.sortField) {
        SortField.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        SortField.date => (a.modified ?? DateTime(0)).compareTo(b.modified ?? DateTime(0)),
        SortField.size => a.size.compareTo(b.size),
      };
      return store.sortAscending ? r : -r;
    }

    l.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return cmp(a, b);
    });
    return l;
  }

  // ---------------- Actions ----------------

  Future<void> _addManualShare() async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ajouter un partage'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nom du dossier partagé',
            hintText: 'ex. photo, home, Public',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Ajouter')),
        ],
      ),
    );
    c.dispose();
    if (name == null || name.isEmpty) return;
    await Store.instance.addManualShare(widget.nasId, name);
    _load();
  }

  Future<void> _newFolder() async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouveau dossier'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nom du dossier'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Créer')),
        ],
      ),
    );
    c.dispose();
    if (name == null || name.isEmpty) return;
    if (RegExp(r'[\\/:*?"<>|]').hasMatch(name)) {
      if (mounted) showMessage(context, 'Caractères interdits : \\ / : * ? " < > |');
      return;
    }
    try {
      await NasSmb.instance.mkdir(widget.nasId, widget.share!, joinPath(widget.path, name));
      await _load(quiet: true);
      if (mounted) showMessage(context, 'Dossier « $name » créé.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _pickAndUpload({required bool media}) async {
    List<LocalFile> files;
    try {
      files = await pickFiles(media: media);
    } catch (e) {
      if (mounted) showMessage(context, 'Impossible d\'accéder aux fichiers du téléphone.');
      return;
    }
    if (!mounted || files.isEmpty) return;
    await uploadFiles(context,
        nasId: widget.nasId, share: widget.share!, dir: widget.path, files: files);
  }

  void _showAddSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Photos et vidéos'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndUpload(media: true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: const Text('Fichiers'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndUpload(media: false);
              },
            ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_rounded),
              title: const Text('Nouveau dossier'),
              onTap: () {
                Navigator.pop(ctx);
                _newFolder();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _sendSharedHere() async {
    final files = SharedInbox.instance.take();
    final nav = Navigator.of(context);
    await uploadFiles(context,
        nasId: widget.nasId, share: widget.share!, dir: widget.path, files: files);
    nav.popUntil((r) => r.isFirst);
  }

  // ---------------- UI ----------------

  PreferredSizeWidget _appBar() {
    if (_searching) {
      return AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => setState(() {
            _searching = false;
            _query.clear();
          }),
        ),
        title: TextField(
          controller: _query,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Rechercher…', border: InputBorder.none),
          onChanged: (_) => setState(() {}),
        ),
      );
    }
    final store = Store.instance;
    final isFav = !_isShareList && store.isFavorite(widget.nasId, widget.share!, widget.path);
    return AppBar(
      title: Text(_title, overflow: TextOverflow.ellipsis),
      bottom: _isShareList ? null : _breadcrumb(),
      actions: [
        if (!_isShareList)
          IconButton(
            tooltip: store.gridView ? 'Affichage en liste' : 'Affichage en grille',
            icon: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Icon(
                store.gridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
                key: ValueKey(store.gridView),
              ),
            ),
            onPressed: () => store.setGridView(!store.gridView),
          ),
        if (!_isShareList)
          IconButton(
            tooltip: 'Rechercher',
            icon: const Icon(Icons.search_rounded),
            onPressed: () => setState(() => _searching = true),
          ),
        if (!_isShareList)
          IconButton(
            tooltip: isFav ? 'Retirer des favoris' : 'Ajouter aux favoris',
            icon: Icon(isFav ? Icons.star_rounded : Icons.star_outline_rounded),
            onPressed: () => store.toggleFavorite(Favorite(
                nasId: widget.nasId, share: widget.share!, path: widget.path, isDir: true)),
          ),
        if (!_isShareList)
          PopupMenuButton<String>(
            tooltip: 'Trier',
            icon: const Icon(Icons.sort_rounded),
            onSelected: (v) {
              final f = SortField.values.byName(v.split(':')[0]);
              store.setSort(f, v.endsWith(':asc'));
            },
            itemBuilder: (_) => [
              for (final (f, label) in [
                (SortField.name, 'Nom'),
                (SortField.date, 'Date'),
                (SortField.size, 'Taille'),
              ])
                for (final asc in [true, false])
                  CheckedPopupMenuItem(
                    value: '${f.name}:${asc ? 'asc' : 'desc'}',
                    checked: store.sortField == f && store.sortAscending == asc,
                    child: Text('$label ${asc ? '↑' : '↓'}'),
                  ),
            ],
          ),
        if (_isShareList)
          IconButton(
            tooltip: 'Ajouter un partage à la main',
            icon: const Icon(Icons.playlist_add_rounded),
            onPressed: _addManualShare,
          ),
        if (!widget.pickMode) const TransfersButton(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _appBar(),
      body: RefreshIndicator(onRefresh: _load, child: _body()),
      floatingActionButton: (!_isShareList && !widget.pickMode && _error == null)
          ? FloatingActionButton.extended(
              tooltip: 'Envoyer / créer',
              onPressed: _showAddSheet,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Ajouter'),
            )
          : null,
      bottomNavigationBar: widget.pickMode
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  height: 56,
                  child: FilledButton.icon(
                    onPressed: _isShareList || _error != null ? null : _sendSharedHere,
                    icon: const Icon(Icons.upload_rounded),
                    label: Text(_isShareList
                        ? 'Ouvrez un partage'
                        : 'Envoyer ici (${SharedInbox.instance.pending.length})'),
                  ),
                ),
              ),
            )
          : null,
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return _errorView(_error!);

    if (_isShareList) {
      final shares = _shares ?? const [];
      if (shares.isEmpty) {
        return _emptyView('Aucun partage trouvé.\nAjoutez-en un avec le bouton en haut à droite.');
      }
      final manual = Store.instance.manualShares(widget.nasId).toSet();
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        itemCount: shares.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          final s = shares[i];
          return Card(
           clipBehavior: Clip.antiAlias,
           child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            leading: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                gradient: AppTheme.nasGradient(widget.nasId),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.folder_shared_rounded, color: Colors.white),
            ),
            title: Text(s, style: const TextStyle(fontWeight: FontWeight.w600)),
            trailing: manual.contains(s)
                ? IconButton(
                    tooltip: 'Retirer de la liste',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () async {
                      await Store.instance.removeManualShare(widget.nasId, s);
                      _load(quiet: true);
                    },
                  )
                : const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => BrowserScreen(
                  nasId: widget.nasId, share: s, path: '', pickMode: widget.pickMode),
            )),
           ),
          );
        },
      );
    }

    final items = _sorted;
    final q = _query.text.trim();
    if (Store.instance.gridView && !widget.pickMode && q.isEmpty) return _grid(items);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 120),
      itemCount: items.length + (q.isNotEmpty ? 1 : 0) + (items.isEmpty && q.isEmpty ? 1 : 0),
      itemBuilder: (context, i) {
        if (q.isNotEmpty) {
          if (i == 0) {
            return ListTile(
              leading: const Icon(Icons.manage_search_rounded),
              title: Text('Chercher « $q » dans les sous-dossiers'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => SearchScreen(
                    nasId: widget.nasId, share: widget.share!, root: widget.path, query: q),
              )),
            );
          }
          i--;
        } else if (items.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: Text('Dossier vide')),
          );
        }
        final e = items[i];
        return ListTile(
          leading: TypeIcon(name: e.name, isDir: e.isDirectory),
          title: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(e.isDirectory
              ? formatDate(e.modified)
              : '${formatSize(e.size)} · ${formatDate(e.modified)}'),
          enabled: !widget.pickMode || e.isDirectory,
          onTap: () {
            if (widget.pickMode) {
              Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => BrowserScreen(
                  nasId: widget.nasId,
                  share: widget.share,
                  path: joinPath(widget.path, e.name),
                  pickMode: true,
                ),
              ));
            } else {
              openEntry(context,
                  nasId: widget.nasId,
                  share: widget.share!,
                  dir: widget.path,
                  entry: e,
                  siblings: items);
            }
          },
          onLongPress: widget.pickMode
              ? null
              : () => showEntryActions(context,
                  nasId: widget.nasId, share: widget.share!, dir: widget.path, entry: e, onChanged: () => _load(quiet: true)),
          trailing: widget.pickMode
              ? null
              : IconButton(
                  tooltip: 'Actions',
                  icon: const Icon(Icons.more_vert_rounded),
                  onPressed: () => showEntryActions(context,
                      nasId: widget.nasId, share: widget.share!, dir: widget.path, entry: e, onChanged: () => _load(quiet: true)),
                ),
        );
      },
    );
  }

  void _onTapEntry(SmbEntry e, List<SmbEntry> items) {
    if (widget.pickMode) {
      if (!e.isDirectory) return;
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => BrowserScreen(
          nasId: widget.nasId,
          share: widget.share,
          path: joinPath(widget.path, e.name),
          pickMode: true,
        ),
      ));
    } else {
      openEntry(context,
          nasId: widget.nasId, share: widget.share!, dir: widget.path, entry: e, siblings: items);
    }
  }

  /// Fil d'Ariane : NAS › partage › dossiers (touchez pour remonter).
  PreferredSizeWidget _breadcrumb() {
    final parts = widget.path.split('/').where((s) => s.isNotEmpty).toList();
    final crumbs = <(String, String?, String)>[
      (nasDef(widget.nasId).label, null, ''),
      (widget.share!, widget.share, ''),
      for (var i = 0; i < parts.length; i++)
        (parts[i], widget.share, parts.sublist(0, i + 1).join('/')),
    ];
    final cs = Theme.of(context).colorScheme;
    return PreferredSize(
      preferredSize: const Size.fromHeight(46),
      child: SizedBox(
        height: 46,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          reverse: true, // le dossier courant reste visible
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          itemCount: crumbs.length,
          separatorBuilder: (_, _) =>
              Icon(Icons.chevron_right_rounded, size: 18, color: cs.onSurfaceVariant),
          itemBuilder: (context, ri) {
            final i = crumbs.length - 1 - ri;
            final (label, share, path) = crumbs[i];
            final current = i == crumbs.length - 1;
            return ActionChip(
              visualDensity: VisualDensity.compact,
              backgroundColor: current ? cs.primaryContainer : null,
              side: current ? BorderSide.none : null,
              avatar: i == 0 ? Icon(nasDef(widget.nasId).icon, size: 16) : null,
              label: Text(label,
                  style: TextStyle(fontWeight: current ? FontWeight.w700 : FontWeight.w500)),
              onPressed: current
                  ? null
                  : () => Navigator.of(context).pushReplacement(PageRouteBuilder<void>(
                        pageBuilder: (_, _, _) => BrowserScreen(
                            nasId: widget.nasId,
                            share: share,
                            path: path,
                            pickMode: widget.pickMode),
                        transitionDuration: Duration.zero,
                      )),
            );
          },
        ),
      ),
    );
  }

  Widget _grid(List<SmbEntry> items) {
    if (items.isEmpty) return _emptyView('Dossier vide');
    final cs = Theme.of(context).colorScheme;
    return GridView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 120),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 170,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.82,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final e = items[i];
        final media = !e.isDirectory && (isImage(e.name) || isVideo(e.name));
        return Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _onTapEntry(e, items),
            onLongPress: () => showEntryActions(context,
                nasId: widget.nasId, share: widget.share!, dir: widget.path, entry: e, onChanged: () => _load(quiet: true)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                    child: media
                        ? RemoteThumb(
                            key: ValueKey('${widget.share}/${widget.path}/${e.name}'),
                            nasId: widget.nasId,
                            share: widget.share!,
                            dir: widget.path,
                            entry: e)
                        : Center(child: TypeIcon(name: e.name, isDir: e.isDirectory, size: 56)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      Text(e.isDirectory ? 'Dossier' : formatSize(e.size),
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _emptyView(String text) => ListView(children: [
        Padding(
          padding: const EdgeInsets.all(48),
          child: Text(text, textAlign: TextAlign.center),
        ),
      ]);

  Widget _errorView(Object e) {
    final code = errorCodeOf(e);
    return ListView(
      padding: const EdgeInsets.all(32),
      children: [
        Icon(
          code == SmbErrorCode.unreachable ? Icons.cloud_off_rounded : Icons.error_outline_rounded,
          size: 64,
          color: Theme.of(context).colorScheme.error,
        ),
        const SizedBox(height: 16),
        Text(errorMessage(e), textAlign: TextAlign.center),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _load,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Réessayer'),
        ),
        if (code == SmbErrorCode.unreachable) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => NasSmb.instance.openTailscale(),
            icon: const Icon(Icons.vpn_lock_rounded),
            label: const Text('Ouvrir Tailscale'),
          ),
        ],
        if (_isShareList && code != SmbErrorCode.unreachable && code != SmbErrorCode.authFailed) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _addManualShare,
            icon: const Icon(Icons.playlist_add_rounded),
            label: const Text('Ajouter un partage à la main'),
          ),
        ],
      ],
    );
  }
}
