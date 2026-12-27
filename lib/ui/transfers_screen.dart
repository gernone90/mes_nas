import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/errors.dart';
import '../core/format.dart';
import '../core/store.dart';
import '../services/transfers.dart';
import 'upload_flow.dart';

class TransfersScreen extends StatelessWidget {
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Transfers.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transferts'),
        actions: [
          IconButton(
            tooltip: 'Effacer les transferts terminés',
            icon: const Icon(Icons.clear_all_rounded),
            onPressed: t.clearFinished,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: t,
        builder: (context, _) {
          final ups = t.uploads.reversed.toList();
          final downs = t.downloads;
          if (ups.isEmpty && downs.isEmpty) {
            return const Center(child: Text('Aucun transfert.'));
          }
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              if (ups.isNotEmpty) const _Header('Envois'),
              for (final u in ups) _TransferTile(item: u),
              if (downs.isNotEmpty) const _Header('Téléchargements'),
              for (final d in downs) _TransferTile(item: d),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  Platform.isIOS
                      ? 'Sur iPhone, un envoi interrompu quand l\'appli passe en arrière-plan '
                          'reprend automatiquement à votre retour dans l\'appli.\n'
                          'Les téléchargements sont dans Fichiers › Sur mon iPhone › Mes NAS.'
                      : 'Les envois continuent en arrière-plan (notification). '
                          'Les téléchargements sont dans Téléchargements/Mes NAS.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall),
      );
}

class _TransferTile extends StatelessWidget {
  const _TransferTile({required this.item});
  final TransferItem item;

  String get _status {
    final i = item;
    switch (i.state) {
      case TState.queued:
        return i.error == SmbErrorCode.unreachable
            ? 'En attente du réseau…'
            : 'En attente…';
      case TState.running:
        return '${formatSize(i.done)} / ${formatSize(i.total)}';
      case TState.succeeded:
        return i.upload ? 'Envoyé' : 'Enregistré${i.savedTo != null ? ' : ${i.savedTo}' : ''}';
      case TState.cancelled:
        return 'Annulé';
      case TState.failed:
        return errorMessage(SmbException(i.error ?? SmbErrorCode.unknown));
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = item;
    final tr = Transfers.instance;
    final cs = Theme.of(context).colorScheme;
    final dest = '${nasDef(i.nasId).label} › ${i.share}${i.dir.isEmpty ? '' : '/${i.dir}'}';
    final actions = <Widget>[
      if (i.active)
        IconButton(
          tooltip: 'Annuler',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => i.upload ? tr.cancelUpload(i) : tr.cancelDownload(i),
        ),
      if (i.state == TState.failed && i.error == SmbErrorCode.exists && i.upload)
        TextButton(
          onPressed: () => resolveUploadConflict(context, i),
          child: const Text('Choisir…'),
        )
      else if (i.state == TState.failed)
        IconButton(
          tooltip: 'Reprendre',
          icon: const Icon(Icons.replay_rounded),
          onPressed: () => i.upload ? tr.retryUpload(i) : tr.retryDownload(i),
        ),
    ];
    return ListTile(
      leading: Icon(
        i.upload ? Icons.upload_rounded : Icons.download_rounded,
        color: i.state == TState.failed ? cs.error : null,
      ),
      title: Text(i.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(dest, maxLines: 1, overflow: TextOverflow.ellipsis),
          if (i.active) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: i.state == TState.running ? i.progress : null),
          ],
          const SizedBox(height: 4),
          Text(_status,
              style: TextStyle(color: i.state == TState.failed ? cs.error : null)),
        ],
      ),
      isThreeLine: true,
      trailing: actions.isEmpty ? null : Row(mainAxisSize: MainAxisSize.min, children: actions),
    );
  }
}
