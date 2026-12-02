import 'dart:typed_data';

/// Hors navigateur : pas de blob (on lit les fichiers directement).
String createBlobUrl(Uint8List bytes, String mime) => '';

void revokeBlobUrl(String url) {}
