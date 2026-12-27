import 'package:material_ui/material_ui.dart';

String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes o';
  const units = ['Ko', 'Mo', 'Go', 'To'];
  double v = bytes / 1024;
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  final s = v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
  return '${s.replaceAll('.', ',')} ${units[i]}';
}

String formatDate(DateTime? d) {
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

String extOf(String name) {
  final i = name.lastIndexOf('.');
  return i <= 0 ? '' : name.substring(i + 1).toLowerCase();
}

const imageExts = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif', 'avif'};
const videoExts = {'mp4', 'm4v', 'mov', 'mkv', 'avi', 'webm', '3gp', 'ts', 'mts', 'm2ts', 'wmv'};
const audioExts = {'mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg', 'opus'};

bool isImage(String n) => imageExts.contains(extOf(n));
bool isVideo(String n) => videoExts.contains(extOf(n));
bool isPdf(String n) => extOf(n) == 'pdf';

const archiveExts = {'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz'};
const docExts = {'doc', 'docx', 'odt', 'txt', 'rtf', 'xls', 'xlsx', 'ods', 'csv', 'ppt', 'pptx', 'odp', 'md'};

/// Catégorie de fichier : folder, image, video, pdf, audio, archive, doc, other.
String kindOf(String name, bool isDir) {
  if (isDir) return 'folder';
  final e = extOf(name);
  if (imageExts.contains(e)) return 'image';
  if (videoExts.contains(e)) return 'video';
  if (e == 'pdf') return 'pdf';
  if (audioExts.contains(e)) return 'audio';
  if (archiveExts.contains(e)) return 'archive';
  if (docExts.contains(e)) return 'doc';
  return 'other';
}

IconData iconFor(String name, bool isDir) => switch (kindOf(name, isDir)) {
      'folder' => Icons.folder_rounded,
      'image' => Icons.image_rounded,
      'video' => Icons.movie_rounded,
      'pdf' => Icons.picture_as_pdf_rounded,
      'audio' => Icons.music_note_rounded,
      'archive' => Icons.folder_zip_rounded,
      'doc' => Icons.description_rounded,
      _ => Icons.insert_drive_file_rounded,
    };

String mimeFor(String name) {
  switch (extOf(name)) {
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'mov':
      return 'video/quicktime';
    case 'mkv':
      return 'video/x-matroska';
    case 'webm':
      return 'video/webm';
    case 'avi':
      return 'video/x-msvideo';
    case '3gp':
      return 'video/3gpp';
    case 'ts':
    case 'mts':
    case 'm2ts':
      return 'video/mp2t';
    case 'wmv':
      return 'video/x-ms-wmv';
    case 'mp3':
      return 'audio/mpeg';
    case 'm4a':
    case 'aac':
      return 'audio/mp4';
    default:
      return 'application/octet-stream';
  }
}

/// Noms masqués : fichiers cachés et dossiers techniques des NAS.
bool isHiddenName(String n) =>
    n.startsWith('.') ||
    n == '@eaDir' ||
    n == '#recycle' ||
    n == '#snapshot' ||
    n == '@Recycle' ||
    n == '@Recently-Snapshot' ||
    n == 'Thumbs.db' ||
    n == 'desktop.ini';

/// "photo.jpg" -> "photo (1).jpg"
String numberedName(String name, int n) {
  final i = name.lastIndexOf('.');
  if (i <= 0) return '$name ($n)';
  return '${name.substring(0, i)} ($n)${name.substring(i)}';
}

String joinPath(String dir, String name) {
  final d = dir.replaceAll(RegExp(r'^/+|/+$'), '');
  return d.isEmpty ? name : '$d/$name';
}

String parentPath(String path) {
  final parts = path.split('/').where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return '';
  parts.removeLast();
  return parts.join('/');
}
