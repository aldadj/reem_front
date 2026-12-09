import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'session_manager.dart';

class LiveException implements Exception {
  LiveException(this.message);
  final String message;
  @override
  String toString() => message;
}

class LiveInfo {
  LiveInfo({
    required this.id,
    required this.title,
    required this.viewerCount,
    required this.peakViewers,
    required this.status,
    required this.userId,
    required this.userName,
    this.userPhoto,
    this.startedAt,
    this.endedAt,
  });

  final int id;
  final String title;
  final int viewerCount;
  final int peakViewers;
  final String status;
  final int userId;
  final String userName;
  final String? userPhoto;
  final DateTime? startedAt;
  final DateTime? endedAt;

  /// Identité LiveKit du présentateur (voir LiveKitToken côté serveur)
  String get hostIdentity => 'u$userId';

  factory LiveInfo.fromJson(Map<String, dynamic> j) {
    final u = j['user'] is Map ? Map<String, dynamic>.from(j['user'] as Map) : <String, dynamic>{};
    return LiveInfo(
      id: int.tryParse('${j['id']}') ?? 0,
      title: (j['title'] ?? '').toString(),
      viewerCount: int.tryParse('${j['viewer_count'] ?? 0}') ?? 0,
      peakViewers: int.tryParse('${j['peak_viewers'] ?? 0}') ?? 0,
      status: (j['status'] ?? 'live').toString(),
      userId: int.tryParse('${u['id']}') ?? 0,
      userName: (u['name'] ?? 'Anonyme').toString(),
      userPhoto: u['profile_photo_path']?.toString(),
      startedAt: DateTime.tryParse('${j['started_at']}'),
      endedAt: DateTime.tryParse('${j['ended_at']}'),
    );
  }
}

class LiveSession {
  LiveSession(this.live, this.url, this.token);
  final LiveInfo live;
  final String url;
  final String token;
}

class LiveService {
  Map<String, String> _headers() => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (SessionManager().authToken != null) 'Authorization': 'Bearer ${SessionManager().authToken}',
      };

  Uri _u(String path) => Uri.parse('${AuthService.baseUrl}$path');

  Never _fail(http.Response r, String fallback) {
    String msg = fallback;
    try {
      final d = jsonDecode(r.body);
      if (d is Map && d['message'] != null) msg = d['message'].toString();
    } catch (_) {}
    throw LiveException(msg);
  }

  Future<List<LiveInfo>> fetchLives() async {
    try {
      final r = await http.get(_u('/lives'), headers: _headers()).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return [];
      final d = jsonDecode(r.body);
      if (d is! List) return [];
      return [for (final e in d) if (e is Map) LiveInfo.fromJson(Map<String, dynamic>.from(e))];
    } catch (_) {
      return [];
    }
  }

  Future<List<LiveInfo>> mine() async {
    try {
      final r = await http.get(_u('/lives/mine'), headers: _headers()).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return [];
      final d = jsonDecode(r.body);
      if (d is! List) return [];
      return [for (final e in d) if (e is Map) LiveInfo.fromJson(Map<String, dynamic>.from(e))];
    } catch (_) {
      return [];
    }
  }

  LiveSession _session(http.Response r) {
    final d = Map<String, dynamic>.from(jsonDecode(r.body) as Map);
    return LiveSession(
      LiveInfo.fromJson(Map<String, dynamic>.from(d['live'] as Map)),
      (d['url'] ?? '').toString(),
      (d['token'] ?? '').toString(),
    );
  }

  Future<LiveSession> start(String title) async {
    try {
      final r = await http
          .post(_u('/lives'), headers: _headers(), body: jsonEncode({'title': title}))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode != 201 && r.statusCode != 200) _fail(r, 'Impossible de démarrer le live.');
      return _session(r);
    } on LiveException {
      rethrow;
    } catch (e) {
      throw LiveException('Impossible de démarrer le live : $e');
    }
  }

  Future<LiveSession> join(int id) async {
    try {
      final r = await http.post(_u('/lives/$id/join'), headers: _headers()).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) _fail(r, 'Ce live est terminé.');
      return _session(r);
    } on LiveException {
      rethrow;
    } catch (e) {
      throw LiveException('Impossible de rejoindre le live : $e');
    }
  }

  Future<void> heartbeat(int id, int viewers) async {
    try {
      await http
          .post(_u('/lives/$id/heartbeat'), headers: _headers(), body: jsonEncode({'viewers': viewers}))
          .timeout(const Duration(seconds: 15));
    } catch (_) {}
  }

  Future<void> end(int id) async {
    try {
      await http.post(_u('/lives/$id/end'), headers: _headers()).timeout(const Duration(seconds: 15));
    } catch (_) {}
  }
}

/// Qui est en direct, partout dans l'app (anneau « LIVE » autour des avatars).
class LiveRegistry {
  LiveRegistry._();

  static final ValueNotifier<Map<int, LiveInfo>> byUser = ValueNotifier<Map<int, LiveInfo>>({});
  static Timer? _timer;

  static LiveInfo? of(int? userId) => userId == null ? null : byUser.value[userId];

  static void start() {
    if (_timer != null) return;
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
  }

  static Future<void> refresh() async {
    final lives = await LiveService().fetchLives();
    byUser.value = {for (final l in lives) l.userId: l};
  }
}
