import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/errors.dart';
import '../core/format.dart';
import '../core/store.dart';
import 'common.dart';
import 'widgets.dart';

final _forbidden = RegExp(r'[\\/:*?"<>|]');

/// Renommer un fichier ou un dossier. Ne remplace jamais un élément existant.
Future<bool> renameEntry(BuildContext context,
    {required String nasId,
    required String share,
    required String dir,
    required SmbEntry entry}) async {
  final c = TextEditingController(text: entry.name);
  // Sélectionne le nom sans l'extension.
  final dot = entry.isDirectory ? -1 : entry.name.lastIndexOf('.');
  c.selection = TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : entry.name.length);
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Renommer'),
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Nouveau nom'),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Renommer')),
      ],
    ),
  );
  c.dispose();
  if (name == null || name.isEmpty || name == entry.name || !context.mounted) return false;
  if (_forbidden.hasMatch(name)) {
    showMessage(context, 'Caractères interdits : \\ / : * ? " < > |');
    return false;
  }
  return _move(context,
      nasId: nasId,
      share: share,
      from: joinPath(dir, entry.name),
      to: joinPath(dir, name),
      entry: entry,
      done: '« ${entry.name} » renommé en « $name ».');
}

/// Déplacer vers un autre dossier du même partage.
Future<bool> moveEntry(BuildContext context,
    {required String nasId,
    required String share,
    required String dir,
    required SmbEntry entry}) async {
  final from = joinPath(dir, entry.name);
  final target = await Navigator.of(context).push<String>(MaterialPageRoute(
    builder: (_) => MoveTargetScreen(
      nasId: nasId,
      share: share,
      path: '',
      movingPath: entry.isDirectory ? from : null,
      itemName: entry.name,
    ),
  ));
  if (target == null || !context.mounted) return false;
  if (target == dir) {
    showMessage(context, 'L\'élément est déjà dans ce dossier.');
    return false;
  }
  return _move(context,
      nasId: nasId,
      share: share,
      from: from,
      to: joinPath(target, entry.name),
      entry: entry,
      done: '« ${entry.name} » déplacé vers ${target.isEmpty ? share : '$share/$target'}.');
}

Future<bool> _move(BuildContext context,
    {required String nasId,
    required String share,
    required String from,
    required String to,
    required SmbEntry entry,
    required String done}) async {
  try {
    final existing = await NasSmb.instance.stat(nasId, share, to);
    if (!context.mounted) return false;
    if (existing != null) {
      showMessage(context, 'Un élément « ${to.split('/').last} » existe déjà à cet endroit.');
      return false;
    }
    await NasSmb.instance.rename(nasId, share, from, to, replace: false);
    // Les favoris suivent l'élément.
    final store = Store.instance;
    if (store.isFavorite(nasId, share, from)) {
      await store.toggleFavorite(Favorite(nasId: nasId, share: share, path: from, isDir: entry.isDirectory));
      await store.toggleFavorite(
          Favorite(nasId: nasId, share: share, path: to, isDir: entry.isDirectory, size: entry.size));
    }
    if (context.mounted) showMessage(context, done);
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

/// Suppression, toujours après confirmation.
Future<bool> deleteEntry(BuildContext context,
    {required String nasId,
    required String share,
    required String dir,
    required SmbEntry entry}) async {
  final cs = Theme.of(context).colorScheme;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.delete_forever_rounded, color: cs.error),
      title: Text(entry.isDirectory ? 'Supprimer ce dossier ?' : 'Supprimer ce fichier ?'),
      content: Text(
        '« ${entry.name} »'
        '${entry.isDirectory ? ' et TOUT son contenu' : ''} sera supprimé du NAS.\n\n'
        'S\'il est activé sur ce dossier partagé, l\'élément ira dans la corbeille du NAS '
        '(#recycle sur Synology, @Recycle sur QNAP), d\'où vous pourrez le restaurer.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Supprimer'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  final path = joinPath(dir, entry.name);
  try {
    await NasSmb.instance.delete(nasId, share, path, isDir: entry.isDirectory);
    final store = Store.instance;
    if (store.isFavorite(nasId, share, path)) {
      await store.toggleFavorite(Favorite(nasId: nasId, share: share, path: path, isDir: entry.isDirectory));
    }
    if (context.mounted) showMessage(context, '« ${entry.name} » supprimé.');
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

/// Choix du dossier de destination (dans le même partage).
class MoveTargetScreen extends StatefulWidget {
  const MoveTargetScreen({
    super.key,
    required this.nasId,
    required this.share,
    required this.path,
    required this.itemName,
    this.movingPath,
  });
  final String nasId;
  final String share;
  final String path;
  final String itemName;

  /// Dossier en cours de déplacement : on ne peut pas le mettre en lui-même.
  final String? movingPath;

  @override
  State<MoveTargetScreen> createState() => _MoveTargetScreenState();
}

class _MoveTargetScreenState extends State<MoveTargetScreen> {
  List<SmbEntry>? _dirs;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await NasSmb.instance.list(widget.nasId, widget.share, widget.path);
      final dirs = l.where((e) => e.isDirectory && !isHiddenName(e.name)).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      if (mounted) setState(() => _dirs = dirs);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  bool _isInsideMoving(String p) {
    final m = widget.movingPath;
    return m != null && (p == m || p.startsWith('$m/'));
  }

  @override
  Widget build(BuildContext context) {
    final here = widget.path.isEmpty ? widget.share : widget.path.split('/').last;
    final blocked = _isInsideMoving(widget.path);
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Déplacer « ${widget.itemName} »',
              style: Theme.of(context).textTheme.bodySmall, overflow: TextOverflow.ellipsis),
          Text(here, overflow: TextOverflow.ellipsis),
        ]),
        actions: [
          IconButton(
            tooltip: 'Annuler',
            icon: const Icon(Icons.close_rounded),
            onPressed: () {
              // Ferme tous les niveaux de choix de dossier.
              final nav = Navigator.of(context);
              nav.popUntil((r) => r.settings.name != _routeName);
              nav.pop();
            },
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(errorMessage(_error!), textAlign: TextAlign.center),
              ),
            )
          : _dirs == null
              ? const Center(child: CircularProgressIndicator())
              : _dirs!.isEmpty
                  ? const Center(child: Text('Aucun sous-dossier'))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 100),
                      itemCount: _dirs!.length,
                      itemBuilder: (context, i) {
                        final d = _dirs![i];
                        final p = joinPath(widget.path, d.name);
                        final disabled = _isInsideMoving(p);
                        return ListTile(
                          enabled: !disabled,
                          leading: TypeIcon(name: d.name, isDir: true),
                          title: Text(d.name),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () async {
                            final r = await Navigator.of(context).push<String>(MaterialPageRoute(
                              settings: const RouteSettings(name: _routeName),
                              builder: (_) => MoveTargetScreen(
                                nasId: widget.nasId,
                                share: widget.share,
                                path: p,
                                itemName: widget.itemName,
                                movingPath: widget.movingPath,
                              ),
                            ));
                            if (r != null && context.mounted) Navigator.pop(context, r);
                          },
                        );
                      },
                    ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            height: 56,
            child: FilledButton.icon(
              onPressed: blocked ? null : () => Navigator.pop(context, widget.path),
              icon: const Icon(Icons.drive_file_move_rounded),
              label: Text(blocked ? 'Impossible ici' : 'Déplacer ici'),
            ),
          ),
        ),
      ),
    );
  }
}

const _routeName = 'move-target';
