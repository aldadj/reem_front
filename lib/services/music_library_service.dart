import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/music_models.dart';
import 'auth_service.dart';
import 'session_manager.dart';

/// Client de l'API REEM MUSIC (Laravel). Remplace l'ancien MusicService.
class MusicLibraryService {
  static final Map<int, _SignedUrl> _urlCache = {};

  Map<String, String> _headers({bool json = false}) {
    final token = SessionManager().authToken;
    return {
      'Accept': 'application/json',
      if (json) 'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('${AuthService.baseUrl}/music/$path').replace(queryParameters: query);

  Never _fail(http.Response r) {
    if (r.statusCode == 410) {
      throw const MusicException("Ce son n'est plus disponible.", gone: true);
    }
    var message = 'REEM MUSIC est indisponible pour le moment (code ${r.statusCode}).';
    try {
      final data = jsonDecode(r.body);
      if (data is Map) {
        if (data['message'] is String) message = data['message'] as String;
        final errors = data['errors'];
        if (errors is Map && errors.isNotEmpty) {
          final first = errors.values.first;
          if (first is List && first.isNotEmpty) message = first.first.toString();
        }
      }
    } catch (_) {}
    throw MusicException(message);
  }

  Future<http.Response> _get(Uri uri, {Duration timeout = const Duration(seconds: 20)}) async {
    try {
      return await http.get(uri, headers: _headers()).timeout(timeout);
    } catch (_) {
      throw const MusicException('Impossible de joindre REEM MUSIC. Vérifie ta connexion.');
    }
  }

  /// endpoint : for-you, trending, popular, new-releases, search, favorites
  Future<MusicPage> list(String endpoint, {int page = 1, String? genre, String? query}) async {
    final r = await _get(_uri(endpoint, {
      'page': '$page',
      'per_page': '20',
      if (genre != null && genre.isNotEmpty) 'genre': genre,
      if (query != null && query.isNotEmpty) 'q': query,
    }), timeout: Duration(seconds: endpoint == 'search' ? 45 : 20)); // la recherche peut interroger tout le catalogue Jamendo
    if (r.statusCode != 200) _fail(r);
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    final items = [
      for (final t in (data['data'] as List? ?? const [])) ReemTrack.fromJson(Map<String, dynamic>.from(t as Map)),
    ];
    final meta = data['meta'];
    return MusicPage(items: items, hasMore: meta is Map && meta['has_more'] == true);
  }

  Future<List<ReemGenre>> genres() async {
    final r = await _get(_uri('genres'));
    if (r.statusCode != 200) _fail(r);
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    return [
      for (final g in (data['data'] as List? ?? const [])) ReemGenre.fromJson(Map<String, dynamic>.from(g as Map)),
    ];
  }

  /// Détail d'un morceau : forme d'onde, durées autorisées, licence. 410 = plus disponible.
  Future<ReemTrack> track(int id) async {
    final r = await _get(_uri('tracks/$id'), timeout: const Duration(seconds: 40));
    if (r.statusCode != 200) _fail(r);
    return ReemTrack.fromJson(Map<String, dynamic>.from(jsonDecode(r.body) as Map));
  }

  /// Lien audio signé (il expire : on le redemande automatiquement quand il approche de la fin).
  Future<String> previewUrl(int id, {bool forceRefresh = false}) async {
    final cached = _urlCache[id];
    if (!forceRefresh && cached != null && cached.expiresAt.isAfter(DateTime.now().add(const Duration(minutes: 2)))) {
      return cached.url;
    }
    final r = await _get(_uri('tracks/$id/preview'));
    if (r.statusCode != 200) _fail(r);
    final data = jsonDecode(r.body) as Map<String, dynamic>;
    final url = data['url'].toString();
    final expires = DateTime.tryParse((data['expires_at'] ?? '').toString()) ?? DateTime.now().add(const Duration(minutes: 15));
    _urlCache[id] = _SignedUrl(url, expires);
    return url;
  }

  /// Télécharge le fichier mp3 complet (uniquement quand l'utilisateur valide son choix).
  Future<Uint8List> downloadAudio(ReemTrack track) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      var url = await previewUrl(track.id, forceRefresh: attempt > 0);
      // Une page en https ne peut pas appeler un lien http : on force https (sauf en local)
      final host = Uri.tryParse(url)?.host ?? '';
      if (url.startsWith('http://') && host != 'localhost' && host != '127.0.0.1' && !host.startsWith('10.') && !host.startsWith('192.168.')) {
        url = url.replaceFirst('http://', 'https://');
      }
      http.Response r;
      try {
        r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 120));
      } on TimeoutException {
        throw const MusicException('Le serveur met trop de temps à préparer ce son. Réessaie dans un instant.');
      } catch (e) {
        throw MusicException('Téléchargement du son impossible (${e.runtimeType}). Réessaie ; si ça continue, préviens le support.');
      }
      if (r.statusCode == 502) throw const MusicException('Ce son est momentanément indisponible. Essaie-en un autre.');
      if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) return r.bodyBytes;
      if (r.statusCode == 410) throw const MusicException("Ce son n'est plus disponible.", gone: true);
      // lien expiré (403) : on en redemande un
    }
    throw const MusicException('Impossible de récupérer ce son.');
  }

  Future<bool> setFavorite(ReemTrack track, bool favorite) async {
    if (!SessionManager().isAuthenticated) {
      throw const MusicException('Connecte-toi pour ajouter des favoris.');
    }
    try {
      final r = favorite
          ? await http
              .post(_uri('favorites'), headers: _headers(json: true), body: jsonEncode({'music_track_id': track.id}))
              .timeout(const Duration(seconds: 15))
          : await http.delete(_uri('favorites/${track.id}'), headers: _headers()).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200 && r.statusCode != 201) _fail(r);
      return favorite;
    } on MusicException {
      rethrow;
    } catch (_) {
      throw const MusicException('Impossible de modifier les favoris. Vérifie ta connexion.');
    }
  }
}

class _SignedUrl {
  const _SignedUrl(this.url, this.expiresAt);

  final String url;
  final DateTime expiresAt;
}
