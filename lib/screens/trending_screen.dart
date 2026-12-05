import 'package:flutter/material.dart';

import '../services/discover_service.dart';
import '../theme/reem_theme.dart';
import 'hashtag_screen.dart';

/// Tendances : hashtags du moment et classement des vidéos les plus populaires.
class TrendingScreen extends StatefulWidget {
  const TrendingScreen({super.key});

  @override
  State<TrendingScreen> createState() => _TrendingScreenState();
}

class _TrendingScreenState extends State<TrendingScreen> {
  List<Map<String, dynamic>> _tags = [];
  List<dynamic> _videos = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final results = await Future.wait([DiscoverService.trendingHashtags(), DiscoverService.trendingVideos()]);
    if (!mounted) return;
    setState(() {
      _tags = results[0] as List<Map<String, dynamic>>;
      _videos = results[1];
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: context.reem.background,
        appBar: AppBar(
          backgroundColor: context.reem.background,
          elevation: 0,
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.local_fire_department_rounded, color: ReemColors.accent),
              SizedBox(width: 6),
              Text('Tendances', style: TextStyle(fontWeight: FontWeight.w800)),
            ],
          ),
          bottom: const TabBar(
            indicatorColor: ReemColors.primary,
            labelStyle: TextStyle(fontWeight: FontWeight.w800),
            tabs: [Tab(text: 'Hashtags'), Tab(text: 'Vidéos')],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: Color(0xFF8F55FF)))
            : TabBarView(
                children: [
                  RefreshIndicator(onRefresh: _load, child: _hashtagList(context)),
                  RefreshIndicator(
                    onRefresh: _load,
                    child: _videos.isEmpty
                        ? ListView(children: [
                            SizedBox(
                              height: 300,
                              child: Center(
                                child: Text('Pas encore de vidéos en tendance.', style: TextStyle(color: context.reem.textMuted)),
                              ),
                            ),
                          ])
                        : buildVideoTiles(context, _videos, ranked: true),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _hashtagList(BuildContext context) {
    if (_tags.isEmpty) {
      return ListView(children: [
        SizedBox(
          height: 300,
          child: Center(
            child: Text('Aucun hashtag en tendance pour le moment.\nAjoute #des #hashtags à tes vidéos !',
                textAlign: TextAlign.center, style: TextStyle(color: context.reem.textMuted)),
          ),
        ),
      ]);
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _tags.length,
      separatorBuilder: (_, __) => Divider(height: 1, color: context.reem.border),
      itemBuilder: (context, i) {
        final t = _tags[i];
        final tag = t['tag'].toString();
        return ListTile(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => HashtagScreen(tag: tag))),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              gradient: i < 3 ? ReemColors.gradient : null,
              color: i < 3 ? null : context.reem.surface,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              '${i + 1}',
              style: TextStyle(color: i < 3 ? Colors.white : context.reem.text, fontWeight: FontWeight.w900),
            ),
          ),
          title: Text('#$tag', style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(
            '${t['videos_count']} vidéo${(t['videos_count'] as num) > 1 ? 's' : ''} · ${compactCount((t['views_count'] as num?) ?? 0)} vues',
            style: TextStyle(color: context.reem.textMuted, fontSize: 12.5),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
        );
      },
    );
  }
}
