import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../utils/video_url.dart';

/// Télécharge en arrière-plan la prochaine vidéo pour réduire son temps de démarrage.
class VideoPreloader {
  VideoPreloader._();

  static const int _ahead = 4;
  static const int _maxFiles = 8;
  static const int _maxBytes = 24 * 1024 * 1024;

  static final Map<String, String> _done = {};
  static final List<String> _order = [];
  static final Set<String> _wanted = {};
  static final Set<String> _inFlight = {};
  static Future<void> _queue = Future<void>.value();
  static Directory? _dir;

  /// Chemin local si la vidéo est déjà complètement téléchargée.
  static String? cachedPath(String url) {
    final path = _done[url];
    if (path == null) return null;
    if (!File(path).existsSync()) {
      _done.remove(url);
      return null;
    }
    return path;
  }

  /// À appeler avec les vidéos qui viennent après celle qu'on regarde.
  static void preload(Iterable<String> urls) {
    final list = urls
        .where((u) => u.startsWith('http'))
        .map(optimizedVideoUrl)
        .take(_ahead)
        .toList();
    _wanted
      ..clear()
      ..addAll(list);
    for (final url in list) {
      if (_done.containsKey(url) || !_inFlight.add(url)) continue;
      _queue = _queue.then((_) => _download(url)).catchError((_) {});
    }
  }

  static Future<Directory> _cacheDir() async {
    final existing = _dir;
    if (existing != null) return existing;
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}reem_preload');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return _dir = dir;
  }

  static Future<void> _download(String url) async {
    // Plus utile (on a déjà défilé plus loin) ou déjà là
    if (!_wanted.contains(url) || _done.containsKey(url)) {
      _inFlight.remove(url);
      return;
    }

    // On laisse d'abord la vidéo en cours se charger
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!_wanted.contains(url)) {
      _inFlight.remove(url);
      return;
    }

    final client = http.Client();
    try {
      final dir = await _cacheDir();
      final name = url.hashCode.toUnsigned(32).toRadixString(16);
      final target = File('${dir.path}${Platform.pathSeparator}$name.mp4');
      final part = File('${target.path}.part');

      final response = await client
          .send(http.Request('GET', Uri.parse(url)))
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return;
      final length = response.contentLength ?? 0;
      if (length > _maxBytes) return;

      final sink = part.openWrite();
      try {
        var received = 0;
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 12),
        )) {
          received += chunk.length;
          if (received > _maxBytes) {
            await sink.close();
            if (part.existsSync()) part.deleteSync();
            return;
          }
          sink.add(chunk);
        }
        await sink.flush();
        await sink.close();
      } catch (_) {
        await sink.close();
        if (part.existsSync()) part.deleteSync();
        return;
      }
      if (target.existsSync()) target.deleteSync();
      await part.rename(target.path);

      _done[url] = target.path;
      _order.remove(url);
      _order.add(url);
      _evict();
    } catch (e) {
      debugPrint('Préchargement vidéo impossible : $e');
    } finally {
      client.close();
      _inFlight.remove(url);
    }
  }

  static void _evict() {
    while (_order.length > _maxFiles) {
      final oldest = _order.removeAt(0);
      if (_wanted.contains(oldest)) {
        _order.add(oldest);
        break;
      }
      final path = _done.remove(oldest);
      if (path != null) {
        try {
          File(path).deleteSync();
        } catch (_) {}
      }
    }
  }
}
