import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:nas_smb/nas_smb.dart';
import 'package:path_provider/path_provider.dart';

/// Un fichier local prêt à être envoyé (copié dans un dossier "staging"
/// de l'appli, pour survivre à la fermeture de l'appli et aux reprises).
class LocalFile {
  LocalFile(this.path, this.name, this.size);
  final String path;
  final String name;
  final int size;
}

final _rnd = Random.secure();
String randomId() => List.generate(16, (_) => _rnd.nextInt(16).toRadixString(16)).join();

Future<Directory> stagingDir() async {
  final base = await getApplicationSupportDirectory();
  final d = Directory('${base.path}/staging/${randomId()}');
  await d.create(recursive: true);
  return d;
}

String _safeName(String n) => n.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

Future<LocalFile> stagePicked(PlatformFile f) async {
  final dir = await stagingDir();
  final name = _safeName(f.name);
  final dest = File('${dir.path}/$name');
  final src = f.path;
  if (src != null) {
    try {
      // Même volume (cache -> données de l'appli) : déplacement instantané.
      await File(src).rename(dest.path);
    } catch (_) {
      await File(src).copy(dest.path);
    }
  } else {
    final sink = dest.openWrite();
    await sink.addStream(f.readAsByteStream());
    await sink.close();
  }
  return LocalFile(dest.path, name, await dest.length());
}

/// [media] : galerie Photos/Vidéos ; sinon sélecteur de fichiers.
Future<List<LocalFile>> pickFiles({required bool media}) async {
  final picked = await FilePicker.pickFiles(
    type: media ? FileType.media : FileType.any,
    darwinOptions: const DarwinOptions(
      // Fichiers originaux (HEIC conservé, pas de conversion en JPEG).
      assetRepresentationMode: DarwinAssetRepresentationMode.current,
    ),
  );
  final out = <LocalFile>[];
  for (final f in picked) {
    out.add(await stagePicked(f));
  }
  return out;
}

/// Android : fichiers reçus via le menu « Partager ».
Future<List<LocalFile>> takeSharedFiles() async {
  if (!Platform.isAndroid) return const [];
  try {
    final l = await NasSmb.instance.takeSharedFiles();
    return l
        .map((m) => LocalFile(
              m['path'] as String,
              m['name'] as String,
              (m['size'] as num).toInt(),
            ))
        .toList();
  } catch (_) {
    return const [];
  }
}

Future<void> deleteStaged(String path) async {
  try {
    final f = File(path);
    if (f.path.contains('/staging/')) {
      await f.delete();
      final parent = f.parent;
      if (await parent.list().isEmpty) await parent.delete();
    }
  } catch (_) {}
}
