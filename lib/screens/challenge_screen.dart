import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../services/auth_service.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import 'hashtag_screen.dart';
import 'video_pager_screen.dart';

/// Défi de la semaine et son classement.
class ChallengeScreen extends StatefulWidget {
  const ChallengeScreen({super.key});

  @override
  State<ChallengeScreen> createState() => _ChallengeScreenState();
}

class _ChallengeScreenState extends State<ChallengeScreen> {
  late Future<Map<String, dynamic>> _data = _load();

  Future<Map<String, dynamic>> _load() async {
    final res = await http.get(Uri.parse('${AuthService.baseUrl}/challenge'), headers: {'Accept': 'application/json'});
    if (res.statusCode != 200) throw 'Erreur ${res.statusCode}';
    return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Défi de la semaine 🏆')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _data,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: TextButton(onPressed: () => setState(() => _data = _load()), child: const Text('Impossible de charger. Réessayer')));
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final data = snap.data!;
          final ranking = (data['ranking'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          final left = DateTime.parse(data['ends_at'] as String).difference(DateTime.now());
          final prizes = data['prizes'] as List;
          return ListView(padding: const EdgeInsets.all(16), children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: const LinearGradient(colors: [ReemColors.violetDeep, ReemColors.primary, ReemColors.pink]),
              ),
              child: Column(children: [
                Text('${data['title']}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
                const SizedBox(height: 6),
                Text('#${data['hashtag']}', style: const TextStyle(color: Colors.white, fontSize: 18)),
                const SizedBox(height: 6),
                Text('Fin dans ${left.inDays} j ${left.inHours % 24} h · ${prizes.join(' / ')} points', style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: '#${data['hashtag']}'));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Hashtag copié. Colle-le dans la description de ta vidéo.')));
                  },
                  child: const Text('Participer : copier le hashtag'),
                ),
              ]),
            ),
            const SizedBox(height: 16),
            if (ranking.isEmpty) const Center(child: Text('Aucune vidéo pour le moment. Sois le premier !')),
            for (var i = 0; i < ranking.length; i++)
              ListTile(
                leading: Text(i < 3 ? const ['🥇', '🥈', '🥉'][i] : '${i + 1}', style: const TextStyle(fontSize: 22)),
                title: Text('${(ranking[i]['user'] as Map?)?['name'] ?? 'Membre'}'),
                subtitle: Text('${ranking[i]['likes_count'] ?? 0} j’aime'),
                trailing: videoThumbnailUrl(ranking[i]) == null
                    ? const Icon(Icons.play_circle_outline)
                    : Image.network(videoThumbnailUrl(ranking[i])!, width: 44, height: 56, fit: BoxFit.cover),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VideoPagerScreen(videos: [toVideoModel(ranking[i])]))),
              ),
          ]);
        },
      ),
    );
  }
}
