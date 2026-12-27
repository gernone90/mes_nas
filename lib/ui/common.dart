import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/errors.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../services/transfers.dart';
import 'browser_screen.dart';
import 'file_ops.dart';
import 'transfers_screen.dart';
import 'viewers.dart';

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

void showError(BuildContext context, Object e) => showMessage(context, errorMessage(e));

/// Icône « Transferts » avec pastille du nombre de transferts en cours.
class TransfersButton extends StatelessWidget {
  const TransfersButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Transfers.instance,
      builder: (context, _) {
        final n = Transfers.instance.activeCount;
        return IconButton(
          tooltip: 'Transferts',
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const TransfersScreen())),
          icon: Badge(
            isLabelVisible: n > 0,
            label: Text('$n'),
            child: const Icon(Icons.swap_vert_rounded),
          ),
        );
      },
    );
  }
}

/// Ouvre un élément : dossier -> navigation, photo/PDF/vidéo -> aperçu,
/// autre -> proposition de téléchargement.
Future<void> openEntry(
  BuildContext context, {
  required String nasId,
  required String share,
  required String dir,
  required SmbEntry entry,
  List<SmbEntry> siblings = const [],
}) async {
  final path = joinPath(dir, entry.name);
  if (entry.isDirectory) {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BrowserScreen(nasId: nasId, share: share, path: path),
    ));
    return;
  }
  if (isImage(entry.name)) {
    final images = siblings.where((e) => !e.isDirectory && isImage(e.name)).toList();
    if (images.isEmpty) images.add(entry);
    final index = images.indexWhere((e) => e.name == entry.name);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ImageViewer(
        nasId: nasId,
        share: share,
        dir: dir,
        images: images,
        initialIndex: index < 0 ? 0 : index,
      ),
    ));
  } else if (isPdf(entry.name)) {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PdfViewer(nasId: nasId, share: share, path: path, entry: entry),
    ));
  } else if (isVideo(entry.name)) {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => VideoScreen(nasId: nasId, share: share, path: path, entry: entry),
    ));
  } else {
    await showEntryActions(context, nasId: nasId, share: share, dir: dir, entry: entry);
  }
}

Future<void> startDownload(BuildContext context,
    {required String nasId,
    required String share,
    required String path,
    required SmbEntry entry}) async {
  showMessage(context, 'Téléchargement de « ${entry.name} » lancé.');
  final t = Transfers.instance;
  await t.startDownload(
      nasId: nasId, share: share, path: path, name: entry.name, size: entry.size);
}

class FavoriteTile extends StatelessWidget {
  const FavoriteTile({
    super.key,
    required this.nasId,
    required this.share,
    required this.path,
    required this.isDir,
    this.size = 0,
    this.onDone,
  });
  final String nasId;
  final String share;
  final String path;
  final bool isDir;
  final int size;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final fav = Store.instance.isFavorite(nasId, share, path);
    return ListTile(
      leading: Icon(fav ? Icons.star_rounded : Icons.star_outline_rounded),
      title: Text(fav ? 'Retirer des favoris' : 'Ajouter aux favoris'),
      onTap: () async {
        await Store.instance.toggleFavorite(
            Favorite(nasId: nasId, share: share, path: path, isDir: isDir, size: size));
        onDone?.call();
      },
    );
  }
}

Future<void> showEntryActions(
  BuildContext context, {
  required String nasId,
  required String share,
  required String dir,
  required SmbEntry entry,
  VoidCallback? onChanged,
}) {
  final path = joinPath(dir, entry.name);
  Widget op(IconData icon, String label, Future<bool> Function() run, {bool danger = false}) {
    final color = danger ? Theme.of(context).colorScheme.error : null;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: () async {
        Navigator.pop(context);
        if (await run()) onChanged?.call();
      },
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(iconFor(entry.name, entry.isDirectory)),
            title: Text(entry.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(entry.isDirectory
                ? formatDate(entry.modified)
                : '${formatSize(entry.size)} · ${formatDate(entry.modified)}'),
          ),
          const Divider(),
          if (!entry.isDirectory)
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: const Text('Télécharger sur le téléphone'),
              onTap: () {
                Navigator.pop(ctx);
                startDownload(context, nasId: nasId, share: share, path: path, entry: entry);
              },
            ),
          FavoriteTile(
            nasId: nasId,
            share: share,
            path: path,
            isDir: entry.isDirectory,
            size: entry.size,
            onDone: () => Navigator.pop(ctx),
          ),
          op(Icons.drive_file_rename_outline_rounded, 'Renommer',
              () => renameEntry(context, nasId: nasId, share: share, dir: dir, entry: entry)),
          op(Icons.drive_file_move_rounded, 'Déplacer',
              () => moveEntry(context, nasId: nasId, share: share, dir: dir, entry: entry)),
          op(Icons.delete_outline_rounded, 'Supprimer',
              () => deleteEntry(context, nasId: nasId, share: share, dir: dir, entry: entry),
              danger: true),
        ],
      ),
    ),
  );
}
