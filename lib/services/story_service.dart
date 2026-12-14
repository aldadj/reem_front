import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'session_manager.dart';

/// Une story (photo ou vidéo visible 24 h).
class StoryItem {
  StoryItem({
    required this.id,
    required this.isVideo,
    required this.mediaUrl,
    this.thumbnailUrl,
    this.caption,
    this.createdAt,
    this.expiresAt,
    this.viewed = false,
    this.viewsCount,
    this.likesCount = 0,
    this.liked = false,
    this.commentsCount = 0,
  });

  final int id;
  final bool isVideo;
  final String mediaUrl;
  final String? thumbnailUrl;
  final String? caption;
  final DateTime? createdAt;
  final DateTime? expiresAt;
  bool viewed;
  int? viewsCount; // renseigné seulement pour mes propres stories
  int likesCount;
  bool liked;
  int commentsCount;

  factory StoryItem.fromJson(Map<String, dynamic> json) {
    return StoryItem(
      id: int.parse('${json['id']}'),
      isVideo: json['media_type'] == 'video',
      mediaUrl: '${json['media_url']}',
      thumbnailUrl: json['thumbnail_url']?.toString(),
      caption: json['caption']?.toString(),
      createdAt: DateTime.tryParse('${json['created_at']}')?.toLocal(),
      expiresAt: DateTime.tryParse('${json['expires_at']}')?.toLocal(),
      viewed: json['viewed'] == true,
      viewsCount: json['views_count'] == null ? null : int.tryParse('${json['views_count']}'),
      likesCount: int.tryParse('${json['likes_count'] ?? 0}') ?? 0,
      liked: json['liked'] == true,
      commentsCount: int.tryParse('${json['comments_count'] ?? 0}') ?? 0,
    );
  }
}

/// Les stories d'une personne.
class StoryGroup {
  StoryGroup({required this.user, required this.isMe, required this.stories, this.isFriend = false});

  final Map<String, dynamic> user;
  final bool isMe;
  final bool isFriend; // abonnement réciproque (Amis)
  final List<StoryItem> stories;

  int get userId => int.tryParse('${user['id']}') ?? -1;
  String get name => '${user['name'] ?? ''}';
  String? get photo => user['profile_photo_path']?.toString();
  bool get hasUnseen => stories.any((story) => !story.viewed);

  factory StoryGroup.fromJson(Map<String, dynamic> json) {
    return StoryGroup(
      user: Map<String, dynamic>.from(json['user'] as Map),
      isMe: json['is_me'] == true,
      isFriend: json['is_friend'] == true,
      stories: (json['stories'] as List)
          .map((item) => StoryItem.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList(),
    );
  }
}

class StoryService {
  final SessionManager _session = SessionManager();

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'Authorization': 'Bearer ${_session.authToken}',
      };

  String get _base => AuthService.baseUrl;

  Future<List<StoryGroup>> fetchStories() async {
    if (!_session.isAuthenticated) return [];
    try {
      final response = await http.get(Uri.parse('$_base/stories'), headers: _headers);
      if (response.statusCode != 200) return [];
      final data = jsonDecode(response.body) as List;
      return data
          .map((group) => StoryGroup.fromJson(Map<String, dynamic>.from(group as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Publie une story. Retourne null si c'est publié, sinon le message d'erreur.
  Future<String?> create({
    String? path,
    Uint8List? bytes,
    String? fileName,
    String? caption,
  }) async {
    try {
      final request = http.MultipartRequest('POST', Uri.parse('$_base/stories'))
        ..headers.addAll(_headers);
      if (caption != null && caption.trim().isNotEmpty) request.fields['caption'] = caption.trim();

      if (bytes != null) {
        request.files.add(http.MultipartFile.fromBytes('media', bytes, filename: fileName ?? 'story.jpg'));
      } else if (path != null) {
        request.files.add(await http.MultipartFile.fromPath('media', path));
      } else {
        return 'Aucun fichier à envoyer.';
      }

      final response = await http.Response.fromStream(await request.send());
      if (response.statusCode == 201) return null;

      final body = jsonDecode(response.body);
      if (body is Map) {
        final errors = body['errors'];
        if (errors is Map && errors.isNotEmpty) {
          final first = errors.values.first;
          if (first is List && first.isNotEmpty) return first.first.toString();
        }
        if (body['message'] != null) return body['message'].toString();
      }
      return 'Impossible de publier la story.';
    } catch (_) {
      return 'Impossible de publier la story. Vérifie ta connexion.';
    }
  }

  Future<bool> delete(int id) async {
    try {
      final response = await http.delete(Uri.parse('$_base/stories/$id'), headers: _headers);
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Qui a une story active (partout dans l'app) : id → a encore des stories non vues.
  Future<Map<int, bool>> fetchActive() async {
    try {
      final response = await http.get(Uri.parse('$_base/stories/active'), headers: _headers);
      if (response.statusCode != 200) return {};
      final result = <int, bool>{};
      for (final item in jsonDecode(response.body) as List) {
        if (item is! Map) continue;
        final id = int.tryParse('${item['user_id']}');
        if (id != null) result[id] = item['has_unseen'] == true;
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  /// Les stories actives d'une personne (null s'il n'y en a pas).
  Future<StoryGroup?> fetchUserGroup(int userId) async {
    try {
      final response = await http.get(Uri.parse('$_base/stories/user/$userId'), headers: _headers);
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      if (body is! Map) return null;
      return StoryGroup.fromJson(Map<String, dynamic>.from(body));
    } catch (_) {
      return null;
    }
  }

  Future<void> markViewed(int id) async {
    try {
      await http.post(Uri.parse('$_base/stories/$id/view'), headers: _headers);
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> viewers(int id) async {
    try {
      final response = await http.get(Uri.parse('$_base/stories/$id/viewers'), headers: _headers);
      if (response.statusCode != 200) return [];
      return (jsonDecode(response.body) as List)
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Aime / n'aime plus. Retourne {liked, likes_count} ou null si ça a échoué.
  Future<Map<String, dynamic>?> toggleLike(int id) async {
    try {
      final response = await http.post(Uri.parse('$_base/stories/$id/like'), headers: _headers);
      if (response.statusCode != 200) return null;
      return Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> comments(int id) async {
    try {
      final response = await http.get(Uri.parse('$_base/stories/$id/comments'), headers: _headers);
      if (response.statusCode != 200) return [];
      return (jsonDecode(response.body) as List)
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Ajoute un commentaire. Retourne le commentaire créé, ou null.
  /// Motif du dernier refus (insulte, spam…) renvoyé par le serveur ; null si autre problème.
  String? lastCommentError;

  Future<Map<String, dynamic>?> addComment(int id, String body) async {
    lastCommentError = null;
    try {
      final response = await http.post(
        Uri.parse('$_base/stories/$id/comments'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode({'body': body}),
      );
      if (response.statusCode == 422) {
        try {
          lastCommentError = (jsonDecode(response.body) as Map)['message']?.toString();
        } catch (_) {}
        return null;
      }
      if (response.statusCode != 201) return null;
      return Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<bool> deleteComment(int id, int commentId) async {
    try {
      final response = await http.delete(Uri.parse('$_base/stories/$id/comments/$commentId'), headers: _headers);
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
