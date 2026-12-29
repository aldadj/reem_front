import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Web : envoi direct d'un fichier vers le stockage (PUT sur une adresse signée),
/// miniature prise dans la vidéo, et écran maintenu allumé pendant l'envoi.
class DirectUpload {
  DirectUpload._();

  static bool get supported => true;

  static Future<bool> put(String url, Uint8List bytes, String contentType, void Function(double) onProgress) {
    final done = Completer<bool>();
    final xhr = web.XMLHttpRequest();
    xhr.open('PUT', url);
    xhr.setRequestHeader('Content-Type', contentType);
    xhr.upload.onprogress = ((web.ProgressEvent e) {
      if (e.lengthComputable && e.total > 0) onProgress(e.loaded / e.total);
    }).toJS;
    xhr.onload = ((web.Event e) {
      if (!done.isCompleted) done.complete(xhr.status >= 200 && xhr.status < 300);
    }).toJS;
    xhr.onerror = ((web.Event e) {
      if (!done.isCompleted) done.complete(false);
    }).toJS;
    xhr.ontimeout = ((web.Event e) {
      if (!done.isCompleted) done.complete(false);
    }).toJS;
    xhr.timeout = 0;
    xhr.send(bytes.toJS);
    return done.future;
  }

  /// Image JPEG prise dans la vidéo (null si le navigateur ne peut pas la lire).
  static Future<Uint8List?> thumbnail(Uint8List videoBytes, String mime) async {
    final result = Completer<Uint8List?>();
    String? objectUrl;
    void finish(Uint8List? data) {
      if (!result.isCompleted) result.complete(data);
      if (objectUrl != null) {
        try {
          web.URL.revokeObjectURL(objectUrl!);
        } catch (_) {}
      }
    }

    try {
      final blob = web.Blob([videoBytes.toJS].toJS, web.BlobPropertyBag(type: mime));
      objectUrl = web.URL.createObjectURL(blob);
      final video = web.document.createElement('video') as web.HTMLVideoElement;
      video.muted = true;
      video.preload = 'auto';
      video.setAttribute('playsinline', '');
      video.onloadeddata = ((web.Event e) {
        try {
          final d = video.duration;
          video.currentTime = d.isFinite && d > 0 ? (d < 1 ? d / 2 : 0.5) : 0.1;
        } catch (_) {
          finish(null);
        }
      }).toJS;
      video.onseeked = ((web.Event e) {
        try {
          final w = video.videoWidth;
          final h = video.videoHeight;
          if (w <= 0 || h <= 0) {
            finish(null);
            return;
          }
          const targetW = 540;
          final canvas = web.document.createElement('canvas') as web.HTMLCanvasElement;
          canvas.width = targetW;
          canvas.height = (h * targetW / w).round();
          final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
          ctx.drawImage(video, 0, 0, canvas.width.toDouble(), canvas.height.toDouble());
          canvas.toBlob(((web.Blob? b) {
            if (b == null) {
              finish(null);
              return;
            }
            b.arrayBuffer().toDart.then((buffer) => finish(buffer.toDart.asUint8List()), onError: (_) => finish(null));
          }).toJS, 'image/jpeg', 0.8.toJS);
        } catch (_) {
          finish(null);
        }
      }).toJS;
      video.onerror = ((web.Event e) => finish(null)).toJS;
      video.src = objectUrl;
      video.load();
    } catch (_) {
      finish(null);
    }
    return result.future.timeout(const Duration(seconds: 10), onTimeout: () {
      finish(null);
      return null;
    });
  }

  /// Safari sur iPhone ignore le volume : couper le son passe par « muted ».
  static void muteVideos(List<String> sources, bool muted) {
    final videos = web.document.querySelectorAll('video');
    for (var i = 0; i < videos.length; i++) {
      final video = videos.item(i) as web.HTMLVideoElement;
      if (sources.contains(video.src)) video.muted = muted;
    }
  }

  static JSObject? _lock;

  /// Empêche la mise en veille de l'écran pendant l'envoi (si le navigateur le permet).
  static Future<void> keepAwake() async {
    try {
      final nav = web.window.navigator as JSObject;
      final wakeLock = nav.getProperty<JSObject?>('wakeLock'.toJS);
      if (wakeLock == null) return;
      final promise = wakeLock.callMethod<JSPromise<JSObject>>('request'.toJS, 'screen'.toJS);
      _lock = await promise.toDart;
    } catch (_) {}
  }

  static Future<void> releaseAwake() async {
    try {
      final lock = _lock;
      _lock = null;
      lock?.callMethod<JSAny?>('release'.toJS);
    } catch (_) {}
  }
}
