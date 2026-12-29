import 'dart:typed_data';

/// Hors web : pas d'envoi direct par le navigateur (l'application mobile a son propre envoi natif).
class DirectUpload {
  DirectUpload._();

  static bool get supported => false;

  static Future<bool> put(String url, Uint8List bytes, String contentType, void Function(double) onProgress) async => false;

  static Future<Uint8List?> thumbnail(Uint8List videoBytes, String mime) async => null;

  static void muteVideos(List<String> sources, bool muted) {}

  static Future<void> keepAwake() async {}

  static Future<void> releaseAwake() async {}
}
