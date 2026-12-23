import 'dart:convert';
import 'package:http/http.dart' as http;
import 'auth_service.dart';

class UserService {
  Future<Map<String, dynamic>?> fetchProfile(int userId, {String? token}) async {
    final response = await http.get(
      Uri.parse('${AuthService.baseUrl}/users/$userId'),
      headers: token != null
          ? {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            }
          : {'Accept': 'application/json'},
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    return null;
  }

  Future<List<dynamic>> fetchUserVideos(int userId, {String? token}) async {
    final response = await http.get(
      Uri.parse('${AuthService.baseUrl}/users/$userId/videos'),
      headers: token != null
          ? {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            }
          : {'Accept': 'application/json'},
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as List<dynamic>;
    }
    return [];
  }

  Future<List<dynamic>> fetchLikedVideos({String? token}) async {
    final response = await http.get(
      Uri.parse('${AuthService.baseUrl}/user/liked-videos'),
      headers: token != null
          ? {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            }
          : {'Accept': 'application/json'},
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as List<dynamic>;
    }
    return [];
  }

  /// Dernier problème rencontré en chargeant Repartages / Favoris (pour l'afficher à l'écran)
  static String? lastListError;

  // Vidéos repartagées par une personne
  Future<List<dynamic>> fetchRepostedVideos(int userId, {String? token}) async {
    try {
      final response = await http.get(
        Uri.parse('${AuthService.baseUrl}/users/$userId/reposted-videos'),
        headers: {
          'Accept': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
      );
      if (response.statusCode == 200) {
        lastListError = null;
        return jsonDecode(response.body) as List<dynamic>;
      }
      lastListError = 'Repartages : le serveur répond ${response.statusCode}';
    } catch (e) {
      lastListError = 'Repartages : connexion impossible';
    }
    return [];
  }

  // Mes favoris (privés)
  Future<List<dynamic>> fetchFavoriteVideos({String? token}) async {
    if (token == null) return [];
    try {
      final response = await http.get(
        Uri.parse('${AuthService.baseUrl}/user/favorite-videos'),
        headers: {'Accept': 'application/json', 'Authorization': 'Bearer $token'},
      );
      if (response.statusCode == 200) {
        lastListError = null;
        return jsonDecode(response.body) as List<dynamic>;
      }
      lastListError = 'Favoris : le serveur répond ${response.statusCode}';
    } catch (e) {
      lastListError = 'Favoris : connexion impossible';
    }
    return [];
  }

  /// Listes Suivis / Abonnés / Amis / Suggestions d'un profil.
  /// Retourne { counts: {following, followers, friends}, users: [...] } ou null en cas d'échec.
  Future<Map<String, dynamic>?> fetchConnections(int userId, String type, {String? token, String query = ''}) async {
    try {
      final uri = Uri.parse('${AuthService.baseUrl}/users/$userId/connections').replace(queryParameters: {
        'type': type,
        if (query.trim().isNotEmpty) 'q': query.trim(),
      });
      final response = await http.get(uri, headers: {
        'Accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      }).timeout(const Duration(seconds: 30));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> toggleFollow(int userId, String token) async {
    final response = await http.post(
      Uri.parse('${AuthService.baseUrl}/users/$userId/follow'),
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      },
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    return null;
  }

  Future<bool> deleteVideo(int videoId, String token) async {
    final response = await http.delete(
      Uri.parse('${AuthService.baseUrl}/videos/$videoId'),
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      },
    );

    return response.statusCode == 200;
  }

  /// Épingle / désépingle une vidéo de son propre profil.
  /// Retourne {ok, pinned, pinned_at, message}.
  Future<Map<String, dynamic>> togglePin(int videoId, String token) async {
    try {
      final response = await http.post(
        Uri.parse('${AuthService.baseUrl}/videos/$videoId/pin'),
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
      );
      Map<String, dynamic> body = {};
      try {
        body = jsonDecode(response.body) as Map<String, dynamic>;
      } catch (_) {}
      if (response.statusCode == 200) {
        return {...body, 'ok': true};
      }
      return {
        'ok': false,
        'message': body['message'] ?? 'Impossible d’épingler cette vidéo.',
      };
    } catch (_) {
      return {'ok': false, 'message': 'Erreur réseau'};
    }
  }
}
