import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../screens/market_screens.dart' show ProductDetailScreen;
import '../screens/mini_dramas_screen.dart' show EpisodePlayerScreen;
import '../services/auth_service.dart';
import '../services/session_manager.dart';
import '../services/video_playback_coordinator.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import 'smooth_progress_bar.dart';

/// Une page du fil d'accueil qui n'est pas une vidéo classique :
///  - `product` : un article de « Vendre sur REEM » avec un bouton Acheter ;
///  - `series`  : le 1er épisode d'un mini-drama ; après 30 s (ou à la fin) un bouton « Suivant » ouvre la saison.
class FeedPromoItem extends StatefulWidget {
  const FeedPromoItem({
    super.key,
    required this.promo,
    required this.feedVisible,
    required this.visibleVideoIndex,
    required this.itemIndex,
  });

  final Map<String, dynamic> promo;
  final ValueNotifier<bool> feedVisible;
  final ValueNotifier<int> visibleVideoIndex;
  final int itemIndex;

  @override
  State<FeedPromoItem> createState() => _FeedPromoItemState();
}

class _FeedPromoItemState extends State<FeedPromoItem> {
  final Object _id = Object();
  Player? _player;
  VideoController? _video;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<bool>? _doneSub;
  StreamSubscription<int?>? _sizeSub;
  bool _showNext = false;
  bool _opening = false;
  bool _opened = false;

  bool get _isSeries => widget.promo['type'] == 'series';
  String? get _videoUrl {
    final raw = widget.promo['video_path']?.toString();
    if (raw == null || raw.isEmpty) return null;
    return absoluteMediaUrl(raw);
  }

  bool get _shouldPlay => widget.feedVisible.value && widget.visibleVideoIndex.value == widget.itemIndex;

  @override
  void initState() {
    super.initState();
    if (_isSeries) {
      widget.feedVisible.addListener(_sync);
      widget.visibleVideoIndex.addListener(_sync);
      // Premier épisode verrouillé (pas de vidéo) : le bouton est tout de suite proposé
      if (_videoUrl == null) _showNext = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    }
  }

  @override
  void dispose() {
    if (_isSeries) {
      widget.feedVisible.removeListener(_sync);
      widget.visibleVideoIndex.removeListener(_sync);
    }
    _posSub?.cancel();
    _doneSub?.cancel();
    _sizeSub?.cancel();
    VideoPlaybackCoordinator.unregister(_id);
    _player?.dispose();
    super.dispose();
  }

  void _ensurePlayer() {
    if (_player != null || _videoUrl == null) return;
    final player = Player();
    _player = player;
    _video = VideoController(player);
    VideoPlaybackCoordinator.register(_id, () async => player.pause());
    _posSub = player.stream.position.listen((p) {
      if (!_showNext && p >= const Duration(seconds: 30) && mounted) setState(() => _showNext = true);
    });
    _doneSub = player.stream.completed.listen((done) {
      if (done && mounted && !_showNext) setState(() => _showNext = true);
    });
    _sizeSub = player.stream.height.listen((_) {
      if (mounted) setState(() {});
    });
    player.open(Media(_videoUrl!), play: false);
    if (mounted) setState(() {});
  }

  // Même règle que les autres vidéos du fil : vertical = plein écran, sinon entière
  BoxFit _fit() {
    if (MediaQuery.sizeOf(context).width >= 768) return BoxFit.contain;
    final w = _player?.state.width;
    final h = _player?.state.height;
    if (w != null && h != null && w > 0 && h > w * 1.2) return BoxFit.cover;
    return BoxFit.contain;
  }

  void _sync() {
    if (!mounted || _opened) return;
    if (_shouldPlay) {
      _ensurePlayer();
      final player = _player;
      if (player != null) {
        VideoPlaybackCoordinator.activate(_id, () async => player.play());
      }
    } else {
      _player?.pause();
    }
  }

  Future<void> _openSeason() async {
    if (_opening) return;
    final id = int.tryParse('${widget.promo['id']}');
    if (id == null) return;
    setState(() => _opening = true);
    _opened = true;
    await _player?.pause();
    try {
      final token = SessionManager().authToken;
      final r = await http.get(
        Uri.parse('${AuthService.baseUrl}/series/$id'),
        headers: {'Accept': 'application/json', if (token != null) 'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 25));
      if (r.statusCode == 200 && mounted) {
        final data = jsonDecode(r.body) as Map;
        final list = data['episodes'];
        final eps = [for (final e in (list is List ? list : const [])) if (e is Map) Map<String, dynamic>.from(e)];
        if (eps.isNotEmpty) {
          await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => EpisodePlayerScreen(
              title: '${widget.promo['title']}',
              episodes: eps,
              // on a déjà vu l'épisode 1 dans le fil : on enchaîne avec le suivant
              start: eps.length > 1 ? 1 : 0,
              seriesId: id,
              price: int.tryParse('${data['price_coins'] ?? widget.promo['price_coins'] ?? 0}') ?? 0,
            ),
          ));
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Impossible d’ouvrir la saison. Réessaie.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Impossible d’ouvrir la saison. Vérifie ta connexion.')));
      }
    }
    _opened = false;
    if (mounted) {
      setState(() => _opening = false);
      _sync();
    }
  }

  void _openProduct() {
    final id = int.tryParse('${widget.promo['id']}');
    if (id == null) return;
    _player?.pause();
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductDetailScreen(id: id)));
  }

  @override
  Widget build(BuildContext context) {
    return _isSeries ? _series(context) : _product(context);
  }

  // ── Article à vendre ─────────────────────────────────────────────────────────
  Widget _product(BuildContext context) {
    final p = widget.promo;
    final images = [for (final i in (p['images'] is List ? p['images'] as List : const [])) if (absoluteMediaUrl('$i') != null) absoluteMediaUrl('$i')!];
    final seller = p['seller'] is Map ? Map<String, dynamic>.from(p['seller'] as Map) : <String, dynamic>{};
    final price = int.tryParse('${p['price_xof'] ?? 0}') ?? 0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openProduct,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF0B0714)),
          if (images.isNotEmpty)
            Image.network(
              images.first,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.image_not_supported_outlined, color: Colors.white38, size: 48)),
            ),
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x66000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
                  stops: [0, 0.2, 0.55, 1],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 56, 16, 0),
              child: Align(alignment: Alignment.topLeft, child: _badge(Icons.storefront_rounded, 'Vendre sur REEM', ReemColors.accent)),
            ),
          ),
          // Texte en bas à gauche : même place que les autres vidéos
          Positioned(
            left: 16,
            bottom: 20,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.66),
              child: IgnorePointer(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${p['title']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800, shadows: reemTextShadow)),
                    const SizedBox(height: 3),
                    Text('$price F CFA', style: const TextStyle(color: ReemColors.gold, fontSize: 17, fontWeight: FontWeight.w900, shadows: reemTextShadow)),
                    if ((seller['name'] ?? '').toString().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text('Vendu par ${seller['name']}${(p['city'] ?? '').toString().isNotEmpty ? ' · ${p['city']}' : ''}',
                            style: const TextStyle(color: Colors.white70, fontSize: 12, shadows: reemTextShadow)),
                      ),
                  ],
                ),
              ),
            ),
          ),
          // Petit bouton « Acheter » à droite (même colonne que les boutons des autres vidéos)
          Positioned(
            right: 10,
            bottom: 20,
            child: GestureDetector(
              onTap: _openProduct,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(color: ReemColors.accent, borderRadius: BorderRadius.circular(16)),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.shopping_bag_rounded, color: Colors.white, size: 15),
                  SizedBox(width: 4),
                  Text('Acheter', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                ]),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Mini drama : 1er épisode ─────────────────────────────────────────────────
  Widget _series(BuildContext context) {
    final p = widget.promo;
    final cover = absoluteMediaUrl('${p['cover'] ?? ''}');
    final user = p['user'] is Map ? Map<String, dynamic>.from(p['user'] as Map) : <String, dynamic>{};
    final video = _video;
    final eps = int.tryParse('${p['episodes_count'] ?? 0}') ?? 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        if (cover != null && video == null)
          Image.network(cover, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
        if (video != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _player?.playOrPause(),
            child: Video(controller: video, fit: _fit(), controls: NoVideoControls),
          ),
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x66000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
                stops: [0, 0.2, 0.55, 1],
              ),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 56, 16, 0),
            child: Align(alignment: Alignment.topLeft, child: _badge(Icons.movie_filter_rounded, 'Mini drama · Saison ${p['season_number'] ?? 1}', ReemColors.primary)),
          ),
        ),
        Positioned(
          left: 16,
          bottom: 20,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.66),
            child: IgnorePointer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${p['title']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800, shadows: reemTextShadow)),
                  const SizedBox(height: 2),
                  Text(
                    '${p['episode_title'] ?? 'Épisode 1'}${eps > 1 ? ' · $eps épisodes' : ''}${(user['name'] ?? '').toString().isNotEmpty ? ' · ${user['name']}' : ''}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12, shadows: reemTextShadow),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Petit bouton « Suivant » toujours visible, à droite, fond transparent
        Positioned(
          right: 10,
          bottom: 20,
          child: GestureDetector(
            onTap: _opening ? null : _openSeason,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.35),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white38),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                _opening
                    ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white))
                    : const Icon(Icons.skip_next_rounded, color: Colors.white, size: 16),
                const SizedBox(width: 3),
                const Text('Suivant', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        ),
        // Même barre d'avancement que toutes les vidéos
        if (_player != null && MediaQuery.sizeOf(context).width < 768)
          Positioned(left: 0, right: 0, bottom: MediaQuery.paddingOf(context).bottom, child: SmoothProgressBar(player: _player!)),
      ],
    );
  }

  Widget _badge(IconData icon, String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: Colors.white, size: 16),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
      ]),
    );
  }
}
