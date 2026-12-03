import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Navigateur : prend [count] images réparties sur la durée de la vidéo (élément <video> + canvas).
/// En cas de problème, renvoie les images déjà prises (la ligne de montage reste utilisable).
Future<List<Uint8List>> captureVideoFrames(String url, int count, double durationMs) async {
  final frames = <Uint8List>[];
  try {
    final video = web.HTMLVideoElement();
    video.muted = true;
    video.preload = 'auto';
    video.setAttribute('playsinline', '');
    video.src = url;
    video.load();

    await _once(video, 'loadeddata', const Duration(seconds: 10));
    final vw = video.videoWidth;
    final vh = video.videoHeight;
    if (vw <= 0 || vh <= 0) return frames;

    const height = 120;
    final width = (height * vw / vh).round().clamp(40, 320);
    final canvas = web.HTMLCanvasElement()
      ..width = width
      ..height = height;
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;

    final seconds = (durationMs > 0 ? durationMs : video.duration * 1000) / 1000;
    for (var i = 0; i < count; i++) {
      final t = seconds * (i + 0.5) / count;
      video.currentTime = t;
      try {
        await _once(video, 'seeked', const Duration(seconds: 4));
      } catch (_) {
        break;
      }
      ctx.drawImage(video, 0, 0, width, height);
      final dataUrl = canvas.toDataURL('image/jpeg', 0.6.toJS);
      final comma = dataUrl.indexOf(',');
      if (comma < 0) continue;
      frames.add(base64Decode(dataUrl.substring(comma + 1)));
    }
    video.removeAttribute('src');
    video.load();
  } catch (_) {
    // ignoré : pas d'images, pas de souci
  }
  return frames;
}

Future<void> _once(web.EventTarget target, String type, Duration timeout) {
  final completer = Completer<void>();
  late final JSFunction handler;
  handler = ((web.Event _) {
    target.removeEventListener(type, handler);
    if (!completer.isCompleted) completer.complete();
  }).toJS;
  target.addEventListener(type, handler);
  return completer.future.timeout(timeout, onTimeout: () {
    target.removeEventListener(type, handler);
    throw TimeoutException(type);
  });
}
