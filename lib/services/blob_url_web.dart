import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Adresse « blob: » locale : le lecteur vidéo peut lire les octets sans les copier en base64.
String createBlobUrl(Uint8List bytes, String mime) {
  final blob = web.Blob(<JSAny>[bytes.toJS].toJS, web.BlobPropertyBag(type: mime));
  return web.URL.createObjectURL(blob);
}

void revokeBlobUrl(String url) {
  if (url.isEmpty) return;
  web.URL.revokeObjectURL(url);
}
