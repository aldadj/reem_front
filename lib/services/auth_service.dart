import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

class AuthService {
  static const String baseUrl = 'https://reem-api-igdv.onrender.com/api';

  /// POST qui tient compte du réveil du serveur (hébergement gratuit : il dort après quelques minutes).
  /// Pendant le réveil, la requête échoue (« Failed to fetch » / 502 / 503) : on réessaie au lieu d'afficher une erreur.
  static Future<http.Response> _retryPost(Uri url, {Map<String, String>? headers, Object? body}) async {
    const waits = [Duration(seconds: 3), Duration(seconds: 6), Duration(seconds: 10)];
    for (var attempt = 0;; attempt++) {
      try {
        final r = await http.post(url, headers: headers, body: body).timeout(const Duration(seconds: 70));
        final waking = r.statusCode == 502 || r.statusCode == 503 || r.statusCode == 504;
        if (!waking || attempt >= waits.length) return r;
      } on http.ClientException {
        if (attempt >= waits.length) rethrow;
      } on TimeoutException {
        if (attempt >= waits.length) rethrow;
      }
      await Future.delayed(waits[attempt]);
    }
  }

  Future<Map<String, dynamic>?> login(
    String email,
    String password,
  ) async {
    try {
      final response = await AuthService._retryPost(
        Uri.parse('$baseUrl/login'),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({
          'email': email,
          'password': password,
        }),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      final error = jsonDecode(response.body);
      throw error['message'] ?? 'Erreur de connexion';
    } catch (e) {
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> register(
    String name,
    String email,
    String password, {
    String? imagePath,
    Uint8List? imageBytes,
    String? imageName,
    String? phone,
  }) async {
    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$baseUrl/register'),
      );

      request.headers.addAll({
        'Accept': 'application/json',
      });

      request.fields['name'] = name;
      request.fields['email'] = email;
      request.fields['password'] = password;
      if (phone != null && phone.trim().isNotEmpty) request.fields['phone'] = phone.trim();

      if (imageBytes != null) {
        request.files.add(
          http.MultipartFile.fromBytes(
            'profile_photo',
            imageBytes,
            filename: imageName ?? 'photo.jpg',
          ),
        );
      } else if (imagePath != null) {
        request.files.add(
          await http.MultipartFile.fromPath(
            'profile_photo',
            imagePath,
          ),
        );
      }

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(
        streamedResponse,
      );

      if (response.statusCode == 201 || response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      final error = jsonDecode(response.body);
      throw error['message'] ?? 'Erreur lors de l\'inscription';
    } catch (e) {
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> getUser(String token) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/user'),
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      return null;
    } catch (e) {
      throw Exception(
        'Erreur lors de la récupération de l\'utilisateur: $e',
      );
    }
  }

  Future<Map<String, dynamic>?> updateProfilePhoto(
    String token,
    String imagePath,
  ) async {
    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$baseUrl/user/profile-photo'),
      );

      request.headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      });

      request.files.add(
        await http.MultipartFile.fromPath(
          'profile_photo',
          imagePath,
        ),
      );

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(
        streamedResponse,
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      final error = jsonDecode(response.body);
      throw error['message'] ?? 'Erreur lors de la mise à jour';
    } catch (e) {
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> updateProfileInfo(
    String token,
    String name,
  ) async {
    try {
      final response = await http.put(
        Uri.parse('$baseUrl/user/info'),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'name': name,
        }),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      final error = jsonDecode(response.body);
      throw error['message'] ??
          'Erreur lors de la mise à jour du profil';
    } catch (e) {
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> deleteProfilePhoto(
    String token,
  ) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrl/user/photo'),
        headers: {
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      final error = jsonDecode(response.body);
      throw error['message'] ??
          'Erreur lors de la suppression';
    } catch (e) {
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> loginWithGoogle(
    String googleToken,
  ) async {
    try {
      final response = await AuthService._retryPost(
        Uri.parse('$baseUrl/google-login'),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(googleToken.startsWith('access:')
            ? {'access_token': googleToken.substring(7)}
            : {'token': googleToken}),
      );

      if (response.statusCode == 200 ||
          response.statusCode == 201 ||
          response.statusCode == 202) {
        return jsonDecode(response.body);
      }

      final error = jsonDecode(response.body);
      throw error['message'] ??
          'Erreur de connexion Google';
    } catch (e) {
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body, String fallbackError) async {
    final response = await AuthService._retryPost(
      Uri.parse('$baseUrl$path'),
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(body),
    );
    Map<String, dynamic> data = {};
    try {
      final d = jsonDecode(response.body);
      if (d is Map<String, dynamic>) data = d;
    } catch (_) {}
    if (response.statusCode >= 200 && response.statusCode < 300) return data;
    throw (data['message'] ?? fallbackError).toString();
  }

  /// Confirme le code reçu par e-mail à la première connexion Google : crée le compte et connecte.
  Future<Map<String, dynamic>> confirmGoogle(String ticket, String code) =>
      _post('/google-confirm', {'ticket': ticket, 'code': code}, 'Code invalide ou expiré.');

  /// Renvoie un code ; la réponse contient un nouveau « ticket » à utiliser ensuite.
  Future<Map<String, dynamic>> resendCode(String ticket) => _post('/auth/code/resend', {'ticket': ticket}, 'Impossible de renvoyer le code.');

  /// Mot de passe oublié : e-mail ou numéro de téléphone du compte.
  Future<Map<String, dynamic>> forgotPassword(String identifier) =>
      _post('/password/forgot', {'identifier': identifier}, 'Impossible d’envoyer le code pour le moment.');

  Future<Map<String, dynamic>> resetPassword(String ticket, String code, String password, String confirmation) => _post(
        '/password/reset',
        {'ticket': ticket, 'code': code, 'password': password, 'password_confirmation': confirmation},
        'Impossible de modifier le mot de passe.',
      );
}
