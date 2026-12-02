import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/web_media.dart';
import 'media_editor_screen.dart';

/// Téléphone / ordinateur : toujours l'éditeur à ligne de clips (une ou plusieurs vidéos / photos).
void launchPublishScreen({
  required dynamic context,
  String? videoPath,
  List<String>? mediaPaths,
  Uint8List? videoBytes,
  String? fileName,
  List<WebMedia>? webMedia,
}) {
  final paths = <String>[
    if (mediaPaths != null) ...mediaPaths.where((p) => p.isNotEmpty),
    if ((mediaPaths == null || mediaPaths.isEmpty) && videoPath != null && videoPath.isNotEmpty) videoPath,
  ];
  if (paths.isEmpty) return;

  Navigator.of(context).pushReplacement(
    MaterialPageRoute(builder: (_) => MediaEditorScreen(mediaPaths: paths)),
  );
}
