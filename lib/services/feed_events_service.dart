import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'session_manager.dart';

/// Collecte des événements de visionnage pour l'algorithme.
/// - les événements sont mis en file (mémoire + stockage local), puis envoyés PAR LOTS en arrière-plan :
///   la lecture vidéo n'attend jamais le réseau ;
/// - chacun porte un identifiant unique : un renvoi après coupure réseau n'est jamais compté deux fois ;
/// - en cas d'échec, les événements restent en file et repartent au prochain essai.
/// L'application n'envoie JAMAIS de score : le serveur valide et décide.
class FeedEvents {
  FeedEvents._();

  static const _queueKey = 'reem_feed_events_queue';
  static const _deviceKey = 'reem_device_id';
  static const _maxQueue = 300;
  static const _batch = 40;

  static final List<Map<String, dynamic>> _queue = [];
  static Timer? _timer;
  static bool _sending = false;
  static bool _loaded = false;
  static String? _deviceId;
  static final Random _rng = Random();

  /// Identifiant anonyme de l'appareil (sert à ne pas compter deux fois un visiteur non connecté).
  static String get deviceId => _deviceId ?? '';

  static Future<void> init() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      var id = prefs.getString(_deviceKey);
      if (id == null || id.length < 8) {
        id = _uid() + _uid();
        await prefs.setString(_deviceKey, id);
      }
      _deviceId = id;
      final raw = prefs.getString(_queueKey);
      if (raw != null) {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final e in list) {
            if (e is Map) _queue.add(Map<String, dynamic>.from(e));
          }
        }
      }
    } catch (_) {
      _deviceId ??= _uid() + _uid();
    }
    _timer ??= Timer.periodic(const Duration(seconds: 20), (_) => flush());
    if (_queue.isNotEmpty) flush();
  }

  static String _uid() => DateTime.now().microsecondsSinceEpoch.toRadixString(36) + _rng.nextInt(1 << 30).toRadixString(36);

  /// Temps regardé d'une vidéo du fil.
  static void watch(int videoId, {required int watchedMs, required int durationMs, int replays = 0}) {
    if (durationMs <= 0) return;
    _add({'type': 'watch', 'video_id': videoId, 'watched_ms': watchedMs, 'duration_ms': durationMs, 'replays': replays});
  }

  /// La personne a ouvert le menu Partager.
  static void share(int videoId) => _add({'type': 'share', 'video_id': videoId});

  static void _add(Map<String, dynamic> e) {
    init();
    e['uid'] = _uid() + _uid();
    _queue.add(e);
    if (_queue.length > _maxQueue) _queue.removeRange(0, _queue.length - _maxQueue);
    _persist();
    if (_queue.length >= 10) flush();
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_queueKey, jsonEncode(_queue));
    } catch (_) {}
  }

  /// Envoie un lot ; peut être appelé à tout moment (application mise en arrière-plan, par exemple).
  static Future<void> flush() async {
    if (_sending || _queue.isEmpty) return;
    _sending = true;
    try {
      while (_queue.isNotEmpty) {
        final batch = _queue.take(_batch).toList();
        final token = SessionManager().authToken;
        final r = await http
            .post(
              Uri.parse('${AuthService.baseUrl}/videos/events'),
              headers: {
                'Accept': 'application/json',
                'Content-Type': 'application/json',
                if (token != null) 'Authorization': 'Bearer $token',
              },
              body: jsonEncode({'device_id': deviceId, 'events': batch}),
            )
            .timeout(const Duration(seconds: 20));
        if (r.statusCode == 200 || r.statusCode == 422) {
          // 422 : lot refusé par la validation, inutile de le renvoyer en boucle
          _queue.removeRange(0, batch.length);
        } else {
          break; // erreur serveur / réseau : on réessaiera plus tard
        }
      }
    } catch (e) {
      debugPrint('[FeedEvents] envoi reporté : $e');
    } finally {
      _sending = false;
      _persist();
    }
  }
}
