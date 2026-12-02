import 'dart:typed_data';

/// Un fichier choisi dans le navigateur (le web n'a pas de chemin de fichier : on garde les octets).
class WebMedia {
  const WebMedia(this.bytes, this.name);

  final Uint8List bytes;
  final String name;

  String get ext {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  bool get isImage => const {'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'gif', 'bmp'}.contains(ext);

  String get mime {
    switch (ext) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'webp':
        return isImage ? 'image/webp' : 'video/webp';
      case 'heic':
      case 'heif':
        return 'image/heic';
      case 'gif':
        return 'image/gif';
      case 'mov':
        return 'video/quicktime';
      case 'webm':
        return 'video/webm';
      case 'mkv':
        return 'video/x-matroska';
      case 'avi':
        return 'video/x-msvideo';
      case '3gp':
        return 'video/3gpp';
      default:
        return 'video/mp4';
    }
  }
}
