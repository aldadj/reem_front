import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'session_manager.dart';

/// Réponse du serveur, simplifiée pour les écrans.
class ApiResult {
  ApiResult(this.status, this.json);

  final int status;
  final dynamic json;

  bool get ok => status >= 200 && status < 300;
  Map<String, dynamic> get map => json is Map ? Map<String, dynamic>.from(json as Map) : <String, dynamic>{};
  bool get needCoins => status == 402 || map['need_coins'] == true;

  String get message {
    final m = map['message'];
    if (m != null && '$m'.isNotEmpty) return '$m';
    if (status == 0) return 'Connexion impossible. Vérifie ton réseau.';
    if (status == 401) return 'Connecte-toi pour continuer.';
    if (status == 429) return 'Trop de demandes. Patiente un instant.';
    return 'Une erreur est survenue ($status).';
  }
}

/// Appels d'API de l'économie REEM (pièces, cadeaux, retraits, boutique).
class Api {
  static Map<String, String> _h({bool json = true}) => {
        'Accept': 'application/json',
        if (json) 'Content-Type': 'application/json',
        if (SessionManager().authToken != null) 'Authorization': 'Bearer ${SessionManager().authToken}',
      };

  static Uri _u(String p) => Uri.parse('${AuthService.baseUrl}$p');

  static Future<ApiResult> _run(Future<http.Response> Function() f, {int seconds = 30}) async {
    try {
      final r = await f().timeout(Duration(seconds: seconds));
      dynamic j;
      try {
        j = jsonDecode(r.body);
      } catch (_) {}
      return ApiResult(r.statusCode, j);
    } catch (_) {
      return ApiResult(0, {'message': 'Connexion impossible. Vérifie ton réseau.'});
    }
  }

  static Future<ApiResult> get(String p) => _run(() => http.get(_u(p), headers: _h()));

  static Future<ApiResult> post(String p, [Map<String, dynamic>? body]) =>
      _run(() => http.post(_u(p), headers: _h(), body: jsonEncode(body ?? {})));

  static Future<ApiResult> put(String p, Map<String, dynamic> body) =>
      _run(() => http.put(_u(p), headers: _h(), body: jsonEncode(body)));

  static Future<ApiResult> delete(String p) => _run(() => http.delete(_u(p), headers: _h()));

  static Future<ApiResult> multipart(String p, Map<String, String> fields, List<http.MultipartFile> files) async {
    try {
      final req = http.MultipartRequest('POST', _u(p))
        ..headers.addAll(_h(json: false))
        ..fields.addAll(fields)
        ..files.addAll(files);
      final r = await http.Response.fromStream(await req.send().timeout(const Duration(minutes: 3)));
      dynamic j;
      try {
        j = jsonDecode(r.body);
      } catch (_) {}
      return ApiResult(r.statusCode, j);
    } catch (_) {
      return ApiResult(0, {'message': 'Envoi impossible. Vérifie ton réseau.'});
    }
  }
}

/// Solde et réglages du portefeuille.
class WalletInfo {
  WalletInfo({
    required this.coins,
    required this.earnings,
    required this.coinValue,
    required this.minWithdrawal,
    required this.feePercent,
    required this.openWithdrawal,
    required this.methods,
    required this.packs,
    this.isAdmin = false,
  });

  final int coins;
  final int earnings;
  final int coinValue;
  final int minWithdrawal;
  final double feePercent;
  final bool openWithdrawal;
  final List<Map<String, dynamic>> methods;
  final List<Map<String, dynamic>> packs;
  final bool isAdmin;

  static List<Map<String, dynamic>> _list(dynamic v) => v is List ? [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)] : [];

  factory WalletInfo.fromJson(Map<String, dynamic> j) => WalletInfo(
        coins: int.tryParse('${j['coins']}') ?? 0,
        earnings: int.tryParse('${j['earnings_xof']}') ?? 0,
        coinValue: int.tryParse('${j['coin_value_xof']}') ?? 10,
        minWithdrawal: int.tryParse('${j['min_withdrawal_xof']}') ?? 1000,
        feePercent: double.tryParse('${j['withdrawal_fee_percent']}') ?? 0,
        openWithdrawal: j['has_open_withdrawal'] == true,
        methods: _list(j['withdraw_methods']),
        packs: _list(j['packs']),
        isAdmin: j['is_admin'] == true,
      );

  static Future<WalletInfo?> load() async {
    if (!SessionManager().isAuthenticated) return null;
    final r = await Api.get('/wallet');
    return r.ok ? WalletInfo.fromJson(r.map) : null;
  }
}

/// 12500 → « 12 500 F »
String fcfa(num n) {
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b F';
}
