import 'package:flutter/material.dart';

import '../models/video.dart' as app_models;
import '../services/auth_service.dart';
import '../services/discover_service.dart';
import '../theme/reem_theme.dart';
import '../widgets/video_thumbnail.dart';
import 'video_pager_screen.dart';

String compactCount(num n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(n >= 10000000 ? 0 : 1)} M';
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)} k';
  return '${n.toInt()}';
}

String _base() => AuthService.baseUrl.replaceFirst(RegExp(r'/api$'), '');

String _abs(String raw) {
  if (raw.isEmpty || raw.startsWith('http')) return raw;
  return '${_base()}${raw.startsWith('/') ? '' : '/'}$raw';
}

String videoUrlOf(Map<String, dynamic> v) => _abs((v['video_url'] ?? v['video_path'] ?? '').toString());

app_models.Video toVideoModel(Map<String, dynamic> v) {
  final copy = Map<String, dynamic>.from(v);
  copy['video_url'] = videoUrlOf(v);
  return app_models.Video.fromJson(copy);
}

/// Grille de vidéos (3 colonnes) réutilisée par la page hashtag et les tendances.
Widget buildVideoTiles(
  BuildContext context,
  List<dynamic> videos, {
  bool ranked = false,
  EdgeInsets padding = const EdgeInsets.all(2),
}) {
  return GridView.builder(
    padding: padding,
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      crossAxisSpacing: 2,
      mainAxisSpacing: 2,
      childAspectRatio: 0.7,
    ),
    itemCount: videos.length,
    itemBuilder: (context, index) {
      final video = Map<String, dynamic>.from(videos[index] as Map);
      final media = videoUrlOf(video);
      final thumb = _abs((video['thumbnail_path'] ?? '').toString());
      return GestureDetector(
        onTap: media.isEmpty
            ? null
            : () {
                final playable = <app_models.Video>[];
                var start = 0;
                for (var i = 0; i < videos.length; i++) {
                  final m = Map<String, dynamic>.from(videos[i] as Map);
                  if (videoUrlOf(m).isEmpty) continue;
                  if (i == index) start = playable.length;
                  playable.add(toVideoModel(m));
                }
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => VideoPagerScreen(videos: playable, initialIndex: start)),
                );
              },
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: const Color(0xFF150E26)),
            VideoThumbnail(thumbnailUrl: thumb, videoUrl: media),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 52,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black.withValues(alpha: 0.65), Colors.transparent],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 6,
              bottom: 5,
              child: Row(
                children: [
                  const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 16),
                  const SizedBox(width: 2),
                  Text(
                    compactCount((video['views_count'] as num?) ?? 0),
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            if (ranked)
              Positioned(
                top: 6,
                left: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    gradient: index < 3 ? ReemColors.gradient : null,
                    color: index < 3 ? null : Colors.black54,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '#${index + 1}',
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// Page d'un hashtag : toutes les vidéos qui l'utilisent, les plus vues d'abord.
class HashtagScreen extends StatefulWidget {
  const HashtagScreen({super.key, required this.tag});

  final String tag;

  @override
  State<HashtagScreen> createState() => _HashtagScreenState();
}

class _HashtagScreenState extends State<HashtagScreen> {
  HashtagResult? _result;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final result = await DiscoverService.hashtag(widget.tag);
    if (!mounted) return;
    setState(() {
      _result = result;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return Scaffold(
      backgroundColor: context.reem.background,
      appBar: AppBar(
        backgroundColor: context.reem.background,
        elevation: 0,
        title: Text('#${widget.tag}', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF8F55FF)))
          : r == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.wifi_off_rounded, size: 44, color: context.reem.textMuted),
                      const SizedBox(height: 10),
                      Text('Impossible de charger ce hashtag', style: TextStyle(color: context.reem.textMuted)),
                      const SizedBox(height: 10),
                      FilledButton(onPressed: _load, child: const Text('Réessayer')),
                    ],
                  ),
                )
              : Column(
                  children: [
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: ReemColors.gradient,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 54,
                            height: 54,
                            decoration: const BoxDecoration(color: Colors.white24, shape: BoxShape.circle),
                            alignment: Alignment.center,
                            child: const Text('#', style: TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900)),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('#${r.tag}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                                const SizedBox(height: 2),
                                Text(
                                  '${r.videosCount} vidéo${r.videosCount > 1 ? 's' : ''} · ${compactCount(r.viewsCount)} vues',
                                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: r.videos.isEmpty
                          ? Center(child: Text('Aucune vidéo pour ce hashtag.', style: TextStyle(color: context.reem.textMuted)))
                          : RefreshIndicator(
                              onRefresh: _load,
                              child: buildVideoTiles(context, r.videos),
                            ),
                    ),
                  ],
                ),
    );
  }
}
