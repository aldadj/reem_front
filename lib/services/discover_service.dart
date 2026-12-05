import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'session_manager.dart';

class SubtitleCue {
  SubtitleCue(this.start, this.end, this.text);

  final double start;
  final double end;
  final String text;
}

class SubtitleResult {
  SubtitleResult(this.status, this.cues);

  /// ready | pending | unavailable
  final String status;
  final List<SubtitleCue> cues;
}

class HashtagResult {
  HashtagResult(this.tag, this.videosCount, this.viewsCount, this.videos);

  final String tag;
  final int videosCount;
  final int viewsCount;
  final List<dynamic> videos;
}

class DiscoverService {
  DiscoverService._();

  static Map<String, String> _headers() {
    final session = SessionManager();
    return {
      'Accept': 'application/json',
      if (session.isAuthenticated) 'Authorization': 'Bearer ${session.authToken}',
    };
  }

  static Future<HashtagResult?> hashtag(String tag) async {
    try {
      final response = await http.get(
        Uri.parse('${AuthService.baseUrl}/hashtags/${Uri.encodeComponent(tag)}/videos'),
        headers: _headers(),
      );
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return HashtagResult(
        (data['tag'] ?? tag).toString(),
        (data['videos_count'] as num?)?.toInt() ?? 0,
        (data['views_count'] as num?)?.toInt() ?? 0,
        (data['videos'] as List?) ?? [],
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<Map<String, dynamic>>> trendingHashtags() async {
    try {
      final response = await http.get(Uri.parse('${AuthService.baseUrl}/trending/hashtags'), headers: _headers());
      if (response.statusCode != 200) return [];
      return (jsonDecode(response.body) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<List<dynamic>> trendingVideos() async {
    try {
      final response = await http.get(Uri.parse('${AuthService.baseUrl}/trending/videos'), headers: _headers());
      if (response.statusCode != 200) return [];
      return jsonDecode(response.body) as List;
    } catch (_) {
      return [];
    }
  }

  static Future<SubtitleResult> subtitles(int videoId) async {
    try {
      final response = await http
          .get(Uri.parse('${AuthService.baseUrl}/videos/$videoId/subtitles'), headers: _headers())
          .timeout(const Duration(seconds: 150));
      if (response.statusCode != 200) return SubtitleResult('unavailable', []);
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final cues = <SubtitleCue>[
        for (final c in (data['cues'] as List? ?? []))
          SubtitleCue(
            (c['start'] as num).toDouble(),
            (c['end'] as num).toDouble(),
            c['text'].toString(),
          ),
      ];
      return SubtitleResult((data['status'] ?? 'unavailable').toString(), cues);
    } catch (_) {
      return SubtitleResult('unavailable', []);
    }
  }
}
