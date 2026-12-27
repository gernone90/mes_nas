import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/format.dart';
import '../services/local_files.dart';
import '../services/transfers.dart';
import 'common.dart';

enum ConflictChoice { rename, replace, cancel }

/// Trouve un nom libre : "photo (1).jpg", "photo (2).jpg"…
Future<String> uniqueRemoteName(String nasId, String share, String dir, String name,
    {Set<String> reserved = const {}}) async {
  for (var n = 1; n < 1000; n++) {
    final candidate = numberedName(name, n);
    if (reserved.contains(candidate)) continue;
    if (await NasSmb.instance.stat(nasId, share, joinPath(dir, candidate)) == null) {
      return candidate;
    }
  }
  throw SmbException(SmbErrorCode.exists);
}

Future<(ConflictChoice, bool)?> askConflict(BuildContext context, String name,
    {required bool more}) {
  var forAll = false;
  return showDialog<(ConflictChoice, bool)>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('Ce fichier existe déjà'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('« $name » existe déjà dans ce dossier. Que voulez-vous faire ?'),
            if (more)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: forAll,
                onChanged: (v) => setState(() => forAll = v ?? false),
                title: const Text('Faire de même pour les suivants'),
              ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, (ConflictChoice.cancel, forAll)),
              child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, (ConflictChoice.replace, forAll)),
              child: const Text('Remplacer')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, (ConflictChoice.rename, forAll)),
              child: const Text('Renommer')),
        ],
      ),
    ),
  );
}

Future<bool> confirmReplace(BuildContext context, String name) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remplacer le fichier ?'),
        content: Text('Le fichier « $name » présent sur le NAS sera remplacé '
            'une fois le nouveau entièrement envoyé et vérifié.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remplacer')),
        ],
      ),
    ) ??
    false;

/// Lance l'envoi de [files] dans [dir], en demandant quoi faire en cas de
/// conflit de nom. Ne remplace jamais sans confirmation explicite.
Future<void> uploadFiles(
  BuildContext context, {
  required String nasId,
  required String share,
  required String dir,
  required List<LocalFile> files,
}) async {
  if (files.isEmpty) return;
  final smb = NasSmb.instance;

  try {
    final total = files.fold<int>(0, (a, f) => a + f.size);
    final free = await smb.freeSpace(nasId, share);
    if (free >= 0 && free < total) {
      for (final f in files) {
        await deleteStaged(f.path);
      }
      if (context.mounted) {
        showMessage(context,
            'Espace insuffisant sur le NAS (${formatSize(free)} libres, ${formatSize(total)} nécessaires).');
      }
      return;
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
    return;
  }

  ConflictChoice? applyAll;
  final reserved = <String>{};
  var started = 0;
  for (var i = 0; i < files.length; i++) {
    final f = files[i];
    var name = f.name;
    var replace = false;
    try {
      final exists = reserved.contains(name) ||
          await smb.stat(nasId, share, joinPath(dir, name)) != null;
      if (exists) {
        var choice = applyAll;
        if (choice == null) {
          if (!context.mounted) return;
          final r = await askConflict(context, name, more: i < files.length - 1);
          choice = r?.$1 ?? ConflictChoice.cancel;
          if (r?.$2 ?? false) applyAll = choice;
        }
        switch (choice) {
          case ConflictChoice.cancel:
            await deleteStaged(f.path);
            continue;
          case ConflictChoice.rename:
            name = await uniqueRemoteName(nasId, share, dir, name, reserved: reserved);
          case ConflictChoice.replace:
            replace = !reserved.contains(name);
            if (!replace) {
              name = await uniqueRemoteName(nasId, share, dir, name, reserved: reserved);
            }
        }
      }
      reserved.add(name);
      await Transfers.instance.enqueueUpload(
        nasId: nasId,
        share: share,
        dir: dir,
        file: f,
        name: name,
        replace: replace,
      );
      started++;
    } catch (e) {
      if (context.mounted) showError(context, e);
      return;
    }
  }
  if (context.mounted && started > 0) {
    showMessage(context, started == 1 ? 'Envoi lancé.' : '$started envois lancés.');
  }
}

/// Résolution d'un conflit détecté pendant l'envoi (erreur EXISTS).
Future<void> resolveUploadConflict(BuildContext context, TransferItem t) async {
  final r = await askConflict(context, t.name, more: false);
  if (r == null || !context.mounted) return;
  switch (r.$1) {
    case ConflictChoice.cancel:
      await Transfers.instance.cancelUpload(t);
    case ConflictChoice.replace:
      if (await confirmReplace(context, t.name)) {
        await Transfers.instance.retryUpload(t, replace: true);
      }
    case ConflictChoice.rename:
      try {
        final n = await uniqueRemoteName(t.nasId, t.share, t.dir, t.name);
        await Transfers.instance.retryUpload(t, newName: n, replace: false);
      } catch (e) {
        if (context.mounted) showError(context, e);
      }
  }
}
