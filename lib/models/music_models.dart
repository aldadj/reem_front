/// Un morceau de REEM MUSIC (bibliothèque sous licence).
class ReemTrack {
  ReemTrack({
    required this.id,
    required this.title,
    required this.artistId,
    required this.artistName,
    this.artistVerified = false,
    this.album,
    this.genre,
    this.genreName,
    this.cover = '',
    this.duration = 0,
    this.usageCount = 0,
    this.playCount = 0,
    this.isFavorite = false,
    this.waveform,
    this.maxClipSeconds,
    this.clipLengths = const [15, 30, 60],
    this.licenseType,
    this.licensor,
  });

  final int id;
  final String title;
  final int artistId;
  final String artistName;
  final bool artistVerified;
  final String? album;
  final String? genre;
  final String? genreName;
  final String cover;
  final int duration; // secondes
  final int usageCount;
  final int playCount;
  bool isFavorite;

  // Détails (GET /music/tracks/{id})
  final List<double>? waveform;
  final int? maxClipSeconds;
  final List<int> clipLengths;
  final String? licenseType;
  final String? licensor;

  String get durationLabel {
    final m = duration ~/ 60;
    final s = (duration % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String? get usageLabel {
    if (usageCount <= 0) return null;
    return usageCount == 1 ? '1 vidéo' : '$usageCount vidéos';
  }

  factory ReemTrack.fromJson(Map<String, dynamic> json) {
    final license = json['license'];
    return ReemTrack(
      id: (json['id'] as num).toInt(),
      title: (json['title'] ?? 'Sans titre').toString(),
      artistId: (json['artist_id'] as num?)?.toInt() ?? 0,
      artistName: (json['artist_name'] ?? '').toString(),
      artistVerified: json['artist_verified'] == true,
      album: json['album']?.toString(),
      genre: json['genre']?.toString(),
      genreName: json['genre_name']?.toString(),
      cover: (json['cover'] ?? '').toString(),
      duration: (json['duration'] as num?)?.toInt() ?? 0,
      usageCount: (json['usage_count'] as num?)?.toInt() ?? 0,
      playCount: (json['play_count'] as num?)?.toInt() ?? 0,
      isFavorite: json['is_favorite'] == true,
      waveform: (json['waveform'] as List?)?.map((e) => (e as num).toDouble()).toList(),
      maxClipSeconds: (json['max_clip_seconds'] as num?)?.toInt(),
      clipLengths: (json['clip_lengths'] as List?)?.map((e) => (e as num).toInt()).toList() ?? const [15, 30, 60],
      licenseType: license is Map ? license['type']?.toString() : null,
      licensor: license is Map ? license['licensor']?.toString() : null,
    );
  }
}

/// Catégorie (genre) : « Afrobeats », « Rap », « Musiques burkinabè »…
class ReemGenre {
  const ReemGenre({required this.id, required this.name, required this.slug, this.tracksCount = 0});

  final int id;
  final String name;
  final String slug;
  final int tracksCount;

  factory ReemGenre.fromJson(Map<String, dynamic> json) => ReemGenre(
        id: (json['id'] as num).toInt(),
        name: (json['name'] ?? '').toString(),
        slug: (json['slug'] ?? '').toString(),
        tracksCount: (json['tracks_count'] as num?)?.toInt() ?? 0,
      );
}

/// Une page de résultats (pagination).
class MusicPage {
  const MusicPage({required this.items, required this.hasMore});

  final List<ReemTrack> items;
  final bool hasMore;
}

/// Erreur de la bibliothèque. [gone] = le son n'est plus disponible (licence retirée ou expirée).
class MusicException implements Exception {
  const MusicException(this.message, {this.gone = false});

  final String message;
  final bool gone;

  @override
  String toString() => message;
}
