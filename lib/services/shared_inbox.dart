import 'package:flutter/foundation.dart';
import 'package:nas_smb/nas_smb.dart';

import 'local_files.dart';

/// Fichiers reçus via le menu « Partager » d'Android, en attente d'une destination.
class SharedInbox extends ChangeNotifier {
  SharedInbox._();
  static final SharedInbox instance = SharedInbox._();

  List<LocalFile> pending = [];

  void init() {
    NasSmb.instance.setOnSharedFiles(fetch);
    fetch();
  }

  Future<void> fetch() async {
    final l = await takeSharedFiles();
    if (l.isEmpty) return;
    pending = [...pending, ...l];
    notifyListeners();
  }

  /// L'utilisateur a choisi une destination : la liste est vidée.
  List<LocalFile> take() {
    final l = pending;
    pending = [];
    notifyListeners();
    return l;
  }

  Future<void> discard() async {
    for (final f in pending) {
      await deleteStaged(f.path);
    }
    pending = [];
    notifyListeners();
  }
}
