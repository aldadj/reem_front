import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'video_interaction_store.dart';

/// Session de l'utilisateur. Le jeton et le profil sont gardés sur l'appareil :
/// on reste connecté après avoir quitté l'application, jusqu'à la déconnexion.
class SessionManager {
  static final SessionManager _instance = SessionManager._internal();

  static const String _tokenKey = 'session_token';
  static const String _userKey = 'session_user';
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  String? _authToken;
  Map<String, dynamic>? _currentUser;

  factory SessionManager() => _instance;

  SessionManager._internal();

  String? get authToken => _authToken;
  Map<String, dynamic>? get currentUser => _currentUser;
  bool get isAuthenticated => _authToken != null;

  /// À appeler une fois au démarrage de l'application.
  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      String? token;
      if (kIsWeb) {
        try {
          token = await _secureStorage.read(key: _tokenKey);
        } catch (_) {}
        if (token == null || token.isEmpty) {
          // Migre les anciennes sessions navigateur vers le stockage securise
          // quand Web Crypto est disponible (HTTPS ou localhost).
          token = prefs.getString(_tokenKey);
          if (token != null && token.isNotEmpty) {
            try {
              await _secureStorage.write(key: _tokenKey, value: token);
              await prefs.remove(_tokenKey);
            } catch (_) {}
          }
        }
      } else {
        token = await _secureStorage.read(key: _tokenKey);
      }
      if (!kIsWeb && (token == null || token.isEmpty)) {
        // Migre les anciennes sessions stockées en clair vers le Keystore.
        token = prefs.getString(_tokenKey);
        if (token != null && token.isNotEmpty) {
          await _secureStorage.write(key: _tokenKey, value: token);
          await prefs.remove(_tokenKey);
        }
      }
      if (token == null || token.isEmpty) return;

      _authToken = token;
      final stored = prefs.getString(_userKey);
      if (stored != null) {
        _currentUser = Map<String, dynamic>.from(jsonDecode(stored) as Map);
      }
      _refreshInBackground();
    } catch (_) {
      // Sans stockage disponible, on reste simplement déconnecté
    }
  }

  // Vérifie que le compte est toujours valide et rafraîchit le profil.
  // Hors connexion : on garde la session (pas de déconnexion par erreur réseau).
  Future<void> _refreshInBackground() async {
    final token = _authToken;
    if (token == null) return;
    try {
      final response = await http.get(
        Uri.parse('${AuthService.baseUrl}/user'),
        headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'},
      );
      if (response.statusCode == 401) {
        clearSession();
      } else if (response.statusCode == 200) {
        final user = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
        _currentUser = {...?_currentUser, ...user};
        _save();
      }
    } catch (_) {}
  }

  void setSession(String token, Map<String, dynamic> user) {
    _authToken = token;
    _currentUser = user;
    _save();
  }

  void setUser(Map<String, dynamic> user) {
    _currentUser = user;
    _save();
  }

  void clearSession() {
    _authToken = null;
    _currentUser = null;
    FollowCache.clear();
    _save();
  }

  /// Révoque le jeton actif sur le serveur avant d'effacer la copie locale.
  Future<void> logout() async {
    final token = _authToken;
    if (token != null && token.isNotEmpty) {
      try {
        await http
            .post(
              Uri.parse('${AuthService.baseUrl}/logout'),
              headers: {
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
              },
            )
            .timeout(const Duration(seconds: 6));
      } catch (_) {
        // La déconnexion locale reste disponible même hors ligne.
      }
    }
    clearSession();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_authToken == null) {
        try {
          await _secureStorage.delete(key: _tokenKey);
        } catch (_) {}
        await prefs.remove(_tokenKey);
        await prefs.remove(_userKey);
      } else {
        if (kIsWeb) {
          try {
            await _secureStorage.write(key: _tokenKey, value: _authToken!);
            await prefs.remove(_tokenKey);
          } catch (_) {
            // Repli pour les navigateurs sans Web Crypto / contexte sÃ©curisÃ©.
            await prefs.setString(_tokenKey, _authToken!);
          }
        } else {
          await _secureStorage.write(key: _tokenKey, value: _authToken!);
          await prefs.remove(_tokenKey);
        }
        if (_currentUser != null) await prefs.setString(_userKey, jsonEncode(_currentUser));
      }
    } catch (_) {}
  }
}
