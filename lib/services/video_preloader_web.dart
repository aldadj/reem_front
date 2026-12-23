import 'package:web/web.dart' as web;

import '../utils/video_url.dart';

/// Web : on demande au navigateur de charger d'avance le début des prochaines vidéos.
class VideoPreloader {
  VideoPreloader._();

  static const int _ahead = 4;
  static const int _maxKept = 8;

  static final Map<String, web.HTMLVideoElement> _elements = {};

  static String? cachedPath(String url) => null;

  static void preload(Iterable<String> urls) {
    final list = urls
        .where((u) => u.startsWith('http'))
        .map(optimizedVideoUrl)
        .take(_ahead)
        .toList();
    for (final url in list) {
      if (_elements.containsKey(url)) continue;
      try {
        final v = web.document.createElement('video') as web.HTMLVideoElement;
        v.preload = 'auto';
        v.muted = true;
        v.setAttribute('playsinline', '');
        v.src = url;
        v.load();
        _elements[url] = v;
      } catch (_) {}
    }
    // On libère les plus anciennes (déjà regardées)
    while (_elements.length > _maxKept) {
      final oldest = _elements.keys.first;
      final el = _elements.remove(oldest);
      try {
        el?.removeAttribute('src');
        el?.load();
      } catch (_) {}
    }
  }
}
