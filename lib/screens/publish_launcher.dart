import 'dart:typed_data';

import '../services/web_media.dart';

import 'publish_launcher_native.dart'
    if (dart.library.js_interop) 'publish_launcher_web.dart';

void openPublishScreen({
  required dynamic context,
  String? videoPath,
  List<String>? mediaPaths,
  Uint8List? videoBytes,
  String? fileName,
  List<WebMedia>? webMedia,
}) {
  launchPublishScreen(
    context: context,
    videoPath: videoPath,
    mediaPaths: mediaPaths,
    videoBytes: videoBytes,
    fileName: fileName,
    webMedia: webMedia,
  );
}
