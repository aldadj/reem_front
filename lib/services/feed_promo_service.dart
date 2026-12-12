import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'session_manager.dart';

/// Publications glissées dans le fil d'accueil : articles « Vendre sur REEM » et 1er épisode des mini-dramas.
class FeedPromoService {
  static Future<List<Map<String, dynamic>>> fetch() async {
    try {
      final token = SessionManager().authToken;
      final r = await http.get(
        Uri.parse('${AuthService.baseUrl}/feed/promos'),
        headers: {'Accept': 'application/json', if (token != null) 'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return [];
      final data = jsonDecode(r.body);
      final list = data is Map ? data['promos'] : null;
      if (list is! List) return [];
      return [
        for (final e in list)
          if (e is Map && (e['type'] == 'product' || e['type'] == 'series'))
            {...Map<String, dynamic>.from(e), '__promo': e['type'], 'promo_key': '${e['type']}-${e['id']}'},
      ];
    } catch (_) {
      return [];
    }
  }
}
