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
              Text('Découvrir', style: TextStyle(fontWeight: FontWeight.w800)),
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
    // Pastilles de la maquette, de la plus suivie à la moins suivie.
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Tendances 🔥', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in _tags)
              ActionChip(
                label: Text('#${t['tag']}  ${compactCount((t['views_count'] as num?) ?? 0)} vues'),
                backgroundColor: context.reem.surface,
                side: BorderSide(color: context.reem.border),
                shape: const StadiumBorder(),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => HashtagScreen(tag: t['tag'].toString())),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
