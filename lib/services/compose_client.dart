import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../services/auth_service.dart';
import '../services/reem_filters.dart';
import '../services/session_manager.dart';
import 'web_media.dart';

/// Un clip à envoyer au serveur de montage.
class ComposeClip {
  const ComposeClip({
    required this.media,
    required this.startMs,
    required this.endMs,
    this.speed = 1.0,
  });

  final WebMedia media;
  final double startMs;
  final double endMs;
  final double speed; // 0,3 à 3
}

/// Montage côté serveur (Laravel + ffmpeg) : sert au web, où ffmpeg ne tourne pas dans le navigateur.
class ComposeClient {
  Future<Uint8List> compose({
    String voice = '',
    Uint8List? overlay,
    required List<ComposeClip> clips,
    required bool mute,
    required ReemFilter filter,
    required bool cropFill,
    required double zoom,
    required double panX,
    required double panY,
    WebMedia? music,
    int? musicTrackId,
    double musicStartMs = 0,
    double originalVolume = 1.0,
    double musicVolume = 1.0,
  }) async {
    final token = SessionManager().authToken;
    if (token == null || token.isEmpty) {
      throw Exception('Tu dois être connecté pour monter une vidéo.');
    }

    final spec = {
      'clips': [
        for (final c in clips)
          {'start_ms': c.startMs.round(), 'end_ms': c.endMs.round(), 'speed': c.speed},
      ],
      'mute': mute,
      'original_volume': originalVolume,
      'music_volume': musicVolume,
      'voice': voice,
      if (musicTrackId != null) 'music_track_id': musicTrackId,
      if (musicTrackId != null || music != null)
        'music_start_ms': musicStartMs.round(),
      'crop_fill': cropFill,
      'zoom': zoom,
      'pan_x': panX,
      'pan_y': panY,
      'filter': {
        'sat': filter.sat,
        'contrast': filter.contrast,
        'brightness': filter.brightness,
        'r': filter.r,
        'g': filter.g,
        'b': filter.b,
        'fade': filter.fade,
        'sepia': filter.sepia,
        'vignette': filter.vignette,
        'grain': filter.grain,
      },
    };

    final request =
        http.MultipartRequest(
            'POST',
            Uri.parse('${AuthService.baseUrl}/compose'),
          )
          ..headers['Authorization'] = 'Bearer $token'
          ..headers['Accept'] = 'application/json'
          ..fields['spec'] = jsonEncode(spec);

    for (final c in clips) {
      request.files.add(
        http.MultipartFile.fromBytes(
          'clips[]',
          c.media.bytes,
          filename: c.media.name,
          contentType: MediaType.parse(c.media.mime),
        ),
      );
    }
    if (overlay != null) {
      request.files.add(http.MultipartFile.fromBytes('overlay', overlay, filename: 'overlay.png'));
    }
    if (music != null) {
      request.files.add(
        http.MultipartFile.fromBytes(
          'music',
          music.bytes,
          filename: music.name,
          contentType: MediaType.parse(_audioMime(music.ext)),
        ),
      );
    }

    final http.StreamedResponse streamed;
    try {
      streamed = await request.send().timeout(const Duration(minutes: 8));
    } catch (_) {
      throw Exception(
        'Le serveur de montage ne répond pas. Vérifie ta connexion et réessaie.',
      );
    }
    final response = await http.Response.fromStream(streamed);

    if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
      return response.bodyBytes;
    }

    var message = 'Le montage a échoué (code ${response.statusCode}).';
    if (response.statusCode == 413)
      message = 'Les fichiers sont trop lourds pour le serveur.';
    try {
      final data = jsonDecode(response.body);
      if (data is Map && data['message'] is String)
        message = data['message'] as String;
    } catch (_) {}
    throw Exception(message);
  }

  String _audioMime(String ext) {
    switch (ext) {
      case 'mp4':
      case 'm4v':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'webm':
        return 'video/webm';
      case 'mkv':
        return 'video/x-matroska';
      case 'wav':
        return 'audio/wav';
      case 'ogg':
        return 'audio/ogg';
      case 'm4a':
      case 'aac':
        return 'audio/aac';
      default:
        return 'audio/mpeg';
    }
  }
}
