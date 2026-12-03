import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'auth_service.dart';

/// Un son de la bibliothèque REEM.
class MusicTrack {
  const MusicTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.durationSec,
    required this.cover,
  });

  final int id;
  final String title;
  final String artist;
  final int durationSec;
  final String cover;

  /// Adresse du fichier mp3 (lecture directe dans le lecteur).
  String get audioUrl => '${AuthService.baseUrl}/music/$id/audio';

  String get durationLabel {
    final m = durationSec ~/ 60;
    final s = (durationSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  factory MusicTrack.fromJson(Map<String, dynamic> json) => MusicTrack(
        id: (json['id'] as num).toInt(),
        title: (json['title'] ?? 'Sans titre').toString(),
        artist: (json['artist'] ?? '').toString(),
        durationSec: (json['duration'] as num?)?.toInt() ?? 0,
        cover: (json['cover'] ?? '').toString(),
      );
}

/// Bibliothèque de sons (serveur Laravel → Jamendo).
class MusicService {
  /// Populaires de la semaine (q vide) ou résultats de recherche.
  Future<List<MusicTrack>> search(String query) async {
    final uri = Uri.parse('${AuthService.baseUrl}/music').replace(
      queryParameters: {if (query.trim().isNotEmpty) 'q': query.trim(), 'limit': '30'},
    );
    final http.Response response;
    try {
      response = await http.get(uri, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw Exception('Impossible de joindre la bibliothèque de sons. Vérifie ta connexion.');
    }
    if (response.statusCode != 200) {
      var message = 'Bibliothèque de sons indisponible (code ${response.statusCode}).';
      try {
        final data = jsonDecode(response.body);
        if (data is Map && data['message'] is String) message = data['message'] as String;
      } catch (_) {}
      throw Exception(message);
    }
    final data = jsonDecode(response.body);
    final list = (data is Map ? data['data'] : null) as List? ?? const [];
    return [for (final item in list) MusicTrack.fromJson(Map<String, dynamic>.from(item as Map))];
  }

  /// Télécharge le fichier mp3 (pour l'utiliser dans le montage).
  Future<Uint8List> download(MusicTrack track) async {
    final response = await http.get(Uri.parse(track.audioUrl)).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw Exception('Impossible de télécharger ce son.');
    }
    return response.bodyBytes;
  }
}
