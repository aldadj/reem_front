import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/web_media.dart';
import 'media_editor_screen.dart';

/// Navigateur : même éditeur que l'application (clips, rognage, filtres, musique).
/// Le montage final est fait par le serveur (ffmpeg), car le navigateur ne peut pas le faire.
void launchPublishScreen({
  required dynamic context,
  String? videoPath,
  List<String>? mediaPaths,
  Uint8List? videoBytes,
  String? fileName,
  List<WebMedia>? webMedia,
}) {
  final items = <WebMedia>[
    if (webMedia != null) ...webMedia.where((m) => m.bytes.isNotEmpty),
    if ((webMedia == null || webMedia.isEmpty) &&
        videoBytes != null &&
        videoBytes.isNotEmpty &&
        fileName != null &&
        fileName.isNotEmpty)
      WebMedia(videoBytes, fileName),
  ];
  if (items.isEmpty) return;

  Navigator.of(context).pushReplacement(
    MaterialPageRoute(builder: (_) => MediaEditorScreen(webMedia: items)),
  );
}
