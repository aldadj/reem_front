import 'dart:typed_data';

/// Hors navigateur, les images de la ligne de montage sont extraites par ffmpeg (VideoEditService.filmstrip).
Future<List<Uint8List>> captureVideoFrames(String url, int count, double durationMs) async => const [];
