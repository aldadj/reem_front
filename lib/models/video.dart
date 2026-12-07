import '../services/auth_service.dart';
import '../utils/platform_helper.dart';

class Video {
  final int id;
  final String title;
  final String? description;
  final String videoUrl;
  final String username;
  final int authorId;
  final String? authorProfilePhotoUrl; // NOUVEAU
  final int likesCount;
  final int commentsCount;
  final bool isLiked;
  final bool isFavorited;
  final bool isAuthorFollowed; // l'utilisateur connecté suit-il l'auteur ?
  final int viewsCount;
  final int repostsCount;
  final bool isReposted;
  final bool isAuthorVerified;
  final bool isAuthorCreator;

  // REEM MUSIC : morceau associé à la vidéo (null = aucun)
  final int? musicTrackId;
  final String? musicTitle;
  final String? musicArtist;
  final String? musicCover;
  final int musicStartMs;
  final int musicEndMs;

  Video({
    required this.id,
    required this.title,
    this.description,
    required this.videoUrl,
    required this.username,
    required this.authorId,
    this.authorProfilePhotoUrl, // NOUVEAU
    required this.likesCount,
    required this.commentsCount,
    required this.isLiked,
    required this.isFavorited,
    this.isAuthorFollowed = false,
    this.viewsCount = 0,
    this.repostsCount = 0,
    this.isReposted = false,
    this.isAuthorVerified = false,
    this.isAuthorCreator = false,
    this.musicTrackId,
    this.musicTitle,
    this.musicArtist,
    this.musicCover,
    this.musicStartMs = 0,
    this.musicEndMs = 0,
  });

  // Convertit le JSON de Laravel en objet Dart
  factory Video.fromJson(Map<String, dynamic> json) {
    String url = json['video_url'] ?? json['video_path'] ?? '';
    if (isAndroidPlatform && (url.contains('localhost') || url.contains('127.0.0.1'))) {
      url = url.replaceAll('localhost', '10.0.2.2').replaceAll('127.0.0.1', '10.0.2.2');
    }
    if (url.isNotEmpty && !url.startsWith('http')) {
      final host = AuthService.baseUrl.replaceFirst(RegExp(r'/api$'), '');
      url = '$host${url.startsWith('/') ? '' : '/'}$url';
    }

    return Video(
      id: json['id'],
      title: json['title'] ?? '',
      description: json['description'],
      videoUrl: url,
      username: json['user']?['name'] ?? 'Anonyme',
      authorId: json['user']?['id'] ?? 0,
      authorProfilePhotoUrl: json['user']?['profile_photo_path'], // NOUVEAU
      likesCount: json['likes_count'] ?? 0,
      commentsCount: json['comments_count'] ?? 0,
      isLiked: json['liked_by_user'] ?? false,
      isFavorited: json['favorited_by_user'] ?? false,
      isAuthorFollowed: json['author_is_followed'] == true,
      viewsCount: (json['views_count'] as num?)?.toInt() ?? 0,
      repostsCount: (json['reposts_count'] as num?)?.toInt() ?? 0,
      isReposted: json['reposted_by_user'] == true,
      isAuthorVerified: json['user']?['is_verified'] == true || json['user']?['is_verified'] == 1,
      isAuthorCreator: json['user']?['is_creator'] == true,
      musicTrackId: (json['music_track_id'] as num?)?.toInt(),
      musicTitle: json['music_title']?.toString(),
      musicArtist: json['music_artist']?.toString(),
      musicCover: json['music_cover']?.toString(),
      musicStartMs: (json['music_start_ms'] as num?)?.toInt() ?? 0,
      musicEndMs: (json['music_end_ms'] as num?)?.toInt() ?? 0,
    );
  }
}