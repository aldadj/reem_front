import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../models/music_models.dart';
import 'music_library_service.dart';

/// Lecteur d'aperçu UNIQUE de REEM MUSIC : lancer un morceau arrête automatiquement le précédent,
/// et il suffit de l'arrêter (stop / release) en quittant la bibliothèque.
class MusicPreview {
  MusicPreview._();

  static final MusicPreview instance = MusicPreview._();

  final MusicLibraryService _service = MusicLibraryService();
  Player? _player;
  final List<StreamSubscription<dynamic>> _subs = [];

  /// Morceau en cours (null = rien)
  final ValueNotifier<int?> currentId = ValueNotifier<int?>(null);
  final ValueNotifier<bool> playing = ValueNotifier<bool>(false);
  final ValueNotifier<bool> loading = ValueNotifier<bool>(false);
  final ValueNotifier<Duration> position = ValueNotifier<Duration>(Duration.zero);

  int _token = 0;
  int _startMs = 0;
  int _endMs = 0;
  bool _loop = false;
  double _volume = 1.0;

  Player _ensure() {
    final existing = _player;
    if (existing != null) return existing;
    final p = Player();
    _player = p;
    _subs.add(p.stream.playing.listen((v) => playing.value = v));
    _subs.add(p.stream.completed.listen((done) {
      if (done) {
        if (_loop) {
          p.seek(Duration(milliseconds: _startMs));
          p.play();
        } else {
          playing.value = false;
        }
      }
    }));
    _subs.add(p.stream.position.listen((pos) {
      position.value = pos;
      if (_endMs > 0 && pos.inMilliseconds >= _endMs) {
        if (_loop) {
          p.seek(Duration(milliseconds: _startMs));
        } else {
          p.pause();
        }
      }
    }));
    return p;
  }

  /// Lance (ou relance) l'écoute. [startMs]/[endMs] : passage à écouter ; [loop] : le répéter.
  Future<void> play(ReemTrack track, {int startMs = 0, int endMs = 0, bool loop = false}) async {
    final token = ++_token;
    final p = _ensure();
    currentId.value = track.id;
    loading.value = true;
    _startMs = startMs;
    _endMs = endMs;
    _loop = loop;
    try {
      var url = await _service.previewUrl(track.id);
      if (token != _token) return;
      try {
        await p.open(Media(url), play: false);
      } catch (_) {
        // lien expiré : on en redemande un
        url = await _service.previewUrl(track.id, forceRefresh: true);
        if (token != _token) return;
        await p.open(Media(url), play: false);
      }
      if (token != _token) return;
      await p.setVolume(_volume * 100);
      if (startMs > 0) await p.seek(Duration(milliseconds: startMs));
      await p.play();
      if (startMs > 0) {
        // certains navigateurs ignorent un « seek » donné trop tôt : on vérifie
        Future<void>.delayed(const Duration(milliseconds: 500), () {
          if (token == _token && position.value.inMilliseconds < startMs - 1500) {
            p.seek(Duration(milliseconds: startMs));
          }
        });
      }
    } catch (e) {
      if (token == _token) {
        currentId.value = null;
        playing.value = false;
      }
      rethrow;
    } finally {
      if (token == _token) loading.value = false;
    }
  }

  Future<void> pause() async {
    await _player?.pause();
  }

  Future<void> resume() async {
    await _player?.play();
  }

  /// Réglage du volume de l'aperçu (0 à 1)
  Future<void> setVolume(double v) async {
    _volume = v.clamp(0.0, 1.0).toDouble();
    await _player?.setVolume(_volume * 100);
  }

  /// Arrête la lecture (le lecteur reste prêt)
  Future<void> stop() async {
    _token++;
    loading.value = false;
    currentId.value = null;
    playing.value = false;
    position.value = Duration.zero;
    try {
      await _player?.pause();
    } catch (_) {}
  }

  /// Libère le lecteur (à appeler en quittant la bibliothèque)
  Future<void> release() async {
    await stop();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    final p = _player;
    _player = null;
    try {
      await p?.dispose();
    } catch (_) {}
  }
}
