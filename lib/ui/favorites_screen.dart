import 'package:material_ui/material_ui.dart';
import 'package:nas_smb/nas_smb.dart';

import '../core/format.dart' show parentPath;
import '../core/store.dart';
import 'browser_screen.dart';
import 'common.dart';
import 'widgets.dart';

class FavoritesScreen extends StatelessWidget {
  const FavoritesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Favoris')),
      body: ListenableBuilder(
        listenable: Store.instance,
        builder: (context, _) {
          final favs = Store.instance.favorites;
          if (favs.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(32),
              child: Center(
                child: Text(
                  'Aucun favori.\nTouchez l\'étoile dans un dossier, ou « ⋮ » sur un '
                  'fichier, pour l\'ajouter ici.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            itemCount: favs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, i) {
              final f = favs[i];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                  leading: TypeIcon(name: f.name, isDir: f.isDir),
                  title: Text(f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${nasDef(f.nasId).label} · ${f.share}/${f.path}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    tooltip: 'Retirer',
                    icon: const Icon(Icons.star_rounded, color: Color(0xFFF5A524)),
                    onPressed: () => Store.instance.toggleFavorite(f),
                  ),
                  onTap: () => openFavorite(context, f),
                ),
              );
            },
          );
        },
      ),
    );
  }

  static Future<void> openFavorite(BuildContext context, Favorite f) async {
    if (f.isDir) {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => BrowserScreen(nasId: f.nasId, share: f.share, path: f.path),
      ));
      return;
    }
    // Infos à jour (taille, date) avant l'aperçu.
    try {
      final st = await NasSmb.instance.stat(f.nasId, f.share, f.path);
      if (!context.mounted) return;
      if (st == null) {
        showMessage(context, 'Ce fichier n\'existe plus à cet emplacement.');
        return;
      }
      final entry = SmbEntry(
          name: f.name, isDirectory: false, size: st.size, modified: st.modified);
      await openEntry(context,
          nasId: f.nasId, share: f.share, dir: parentPath(f.path), entry: entry);
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}
