import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:share_plus/share_plus.dart';

import '../screens/auth_screen.dart';
import '../screens/chat_screen.dart';
import '../screens/market_screens.dart' show ProductDetailScreen;
import '../screens/mini_dramas_screen.dart' show EpisodePlayerScreen;
import '../screens/economy_screens.dart' show GiftSent, showGiftSheet;
import '../services/auth_service.dart';
import '../services/session_manager.dart';
import '../services/video_playback_coordinator.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import 'smooth_progress_bar.dart';

/// Une page du fil d'accueil qui n'est pas une vidéo classique :
///  - `product` : un article de « Vendre sur REEM » avec un bouton Acheter ;
///  - `series`  : le 1er épisode d'un mini-drama avec, sous la vidéo, le bandeau « Related drama · Titre » qui ouvre le lecteur.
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
  bool _showNext = false; // 30 s vues (ou fin) : on ouvre directement l'épisode 2
  bool _liked = false;
  int _likes = 0;
  int _commentCount = 0;
  bool _favorited = false;
  bool _interactionBusy = false;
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
    _liked = widget.promo['liked'] == true;
    _likes = int.tryParse('${widget.promo['likes_count'] ?? 0}') ?? 0;
    _commentCount = int.tryParse('${widget.promo['comments_count'] ?? 0}') ?? 0;
    _favorited = widget.promo['favorited'] == true;
    if (_isSeries) {
      widget.feedVisible.addListener(_sync);
      widget.visibleVideoIndex.addListener(_sync);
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
              // épisode 1 déjà vu (30 s ou fin) : on enchaîne avec le 2, sinon on commence au 1
              start: (_showNext && eps.length > 1) ? 1 : 0,
              authorPhoto: (widget.promo['user'] is Map) ? (widget.promo['user'] as Map)['profile_photo_path']?.toString() : null,
              authorName: (widget.promo['user'] is Map) ? '${(widget.promo['user'] as Map)['name'] ?? ''}' : null,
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

  Future<void> _toggleLike() async {
    if (_interactionBusy) return;
    final token = SessionManager().authToken;
    if (token == null) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AuthScreen()));
      return;
    }
    final id = int.tryParse('${widget.promo['id']}');
    if (id == null) return;
    setState(() => _interactionBusy = true);
    // affichage immédiat, puis confirmation du serveur
    setState(() {
      _liked = !_liked;
      _likes = math.max(0, _likes + (_liked ? 1 : -1));
    });
    try {
      final r = await http.post(
        Uri.parse('${AuthService.baseUrl}/${_isSeries ? 'series' : 'products'}/$id/like'),
        headers: {'Accept': 'application/json', 'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 20));
      if (r.statusCode == 200 && mounted) {
        final d = jsonDecode(r.body) as Map;
        setState(() {
          _liked = d['liked'] == true;
          _likes = int.tryParse('${d['likes_count'] ?? _likes}') ?? _likes;
        });
      } else if (mounted) {
        setState(() {
          _liked = !_liked;
          _likes = math.max(0, _likes + (_liked ? 1 : -1));
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _liked = !_liked;
          _likes = math.max(0, _likes + (_liked ? 1 : -1));
        });
      }
    } finally {
      if (mounted) setState(() => _interactionBusy = false);
    }
  }

  Future<void> _toggleFavorite() async {
    if (_interactionBusy) return;
    final token = SessionManager().authToken;
    if (token == null) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AuthScreen()));
      return;
    }
    final id = int.tryParse('${widget.promo['id']}');
    if (id == null) return;
    final previous = _favorited;
    setState(() {
      _interactionBusy = true;
      _favorited = !previous;
    });
    try {
      final r = await http.post(
        Uri.parse('${AuthService.baseUrl}/feed/${_isSeries ? 'series' : 'product'}/$id/favorite'),
        headers: {'Accept': 'application/json', 'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 20));
      if (r.statusCode == 200 && mounted) {
        final data = jsonDecode(r.body) as Map;
        setState(() => _favorited = data['favorited'] == true);
      } else if (mounted) {
        setState(() => _favorited = previous);
      }
    } catch (_) {
      if (mounted) setState(() => _favorited = previous);
    } finally {
      if (mounted) setState(() => _interactionBusy = false);
    }
  }

  Future<void> _openComments() async {
    final id = int.tryParse('${widget.promo['id']}');
    if (id == null) return;
    final added = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FeedPromoCommentsSheet(type: _isSeries ? 'series' : 'product', id: id),
    );
    if (added != null && mounted) setState(() => _commentCount += added);
  }

  Future<void> _shareSeries() async {
    final id = int.tryParse('${widget.promo['id']}');
    if (id == null) return;
    await Share.share('${widget.promo['title']} — découvre ce mini-drama sur REEM : https://reem-front.pages.dev/?series=$id');
  }

  Future<void> _sendSeriesGift() async {
    final id = int.tryParse('${widget.promo['id']}');
    if (id == null) return;
    await showGiftSheet(context, targetType: 'series', targetId: id, onSent: (GiftSent sent) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${sent.emoji} ${sent.name} envoyé')));
    });
  }

  void _contactSeller() {
    final token = SessionManager().authToken;
    if (token == null) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AuthScreen()));
      return;
    }
    final seller = widget.promo['seller'] is Map ? Map<String, dynamic>.from(widget.promo['seller'] as Map) : <String, dynamic>{};
    final sid = int.tryParse('${seller['id']}');
    if (sid == null) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(otherUserId: sid, otherUserName: '${seller['name'] ?? 'Vendeur'}')));
  }

  Widget _sideButton(IconData icon, String label, VoidCallback onTap, {Color color = Colors.white}) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: color, size: 32, shadows: const [Shadow(color: Color(0x88000000), blurRadius: 6)]),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, shadows: reemTextShadow)),
        ]),
      ),
    );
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
              padding: const EdgeInsets.fromLTRB(16, 104, 16, 0), // sous l’en-tête et ses onglets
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
                        padding: const EdgeInsets.only(top: 7),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          CircleAvatar(
                            radius: 11,
                            backgroundColor: Colors.white24,
                            backgroundImage: absoluteMediaUrl('${seller['profile_photo_path'] ?? ''}') == null
                                ? null
                                : NetworkImage(absoluteMediaUrl('${seller['profile_photo_path']}')!),
                            child: absoluteMediaUrl('${seller['profile_photo_path'] ?? ''}') == null
                                ? const Icon(Icons.person, size: 13, color: Colors.white70)
                                : null,
                          ),
                          const SizedBox(width: 6),
                          Flexible(child: Text('${seller['name']}${(p['city'] ?? '').toString().isNotEmpty ? ' · ${p['city']}' : ''}',
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70, fontSize: 12, shadows: reemTextShadow))),
                        ]),
                      ),
                  ],
                ),
              ),
            ),
          ),
          // Colonne de droite : aimer, contacter le vendeur, petit bouton Acheter
          Positioned(
            right: 8,
            bottom: 20,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _sideButton(_liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, _likes > 0 ? '$_likes' : 'J’aime', _toggleLike, color: _liked ? const Color(0xFFFF3B5C) : Colors.white),
              _sideButton(Icons.mode_comment_outlined, _commentCount > 0 ? '$_commentCount' : 'Commenter', _openComments),
              _sideButton(_favorited ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, _favorited ? 'Enregistré' : 'Favori', _toggleFavorite, color: _favorited ? ReemColors.gold : Colors.white),
              _sideButton(Icons.chat_bubble_outline_rounded, 'Contacter', _contactSeller),
              const SizedBox(height: 6),
              GestureDetector(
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
            ]),
          ),
        ],
      ),
    );
  }

  // ── Mini drama : vidéo + bandeau « Related drama » dessous ─────────────────────
  Widget _series(BuildContext context) {
    final p = widget.promo;
    final cover = absoluteMediaUrl('${p['cover'] ?? ''}');
    final video = _video;
    return Column(
      children: [
        Expanded(
          child: Stack(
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
                      stops: [0, 0.2, 0.6, 1],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 90,
                bottom: 12,
                child: IgnorePointer(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${p['episode_title'] ?? 'Épisode 1'}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700, shadows: reemTextShadow)),
                    const SizedBox(height: 7),
                    if (p['user'] is Map) Text('Par ${(p['user'] as Map)['name'] ?? 'Créateur'}', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 12, shadows: reemTextShadow)),
                  ]),
                ),
              ),
              Positioned(right: 8, bottom: 42, child: Column(mainAxisSize: MainAxisSize.min, children: [
                _sideButton(_liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, _likes > 0 ? '$_likes' : 'J’aime', _toggleLike, color: _liked ? const Color(0xFFFF3B5C) : Colors.white),
                _sideButton(Icons.mode_comment_outlined, _commentCount > 0 ? '$_commentCount' : 'Commentaires', _openComments),
                _sideButton(_favorited ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, 'Favori', _toggleFavorite, color: _favorited ? ReemColors.gold : Colors.white),
                _sideButton(Icons.card_giftcard_rounded, 'Cadeau', _sendSeriesGift),
                _sideButton(Icons.share_outlined, 'Partager', _shareSeries),
              ])),
            ],
          ),
        ),
        // Bandeau noir sous la vidéo : touche pour ouvrir le drama
        GestureDetector(
          onTap: _opening ? null : _openSeason,
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: double.infinity,
            color: Colors.black,
            padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
            child: Row(children: [
              const Icon(Icons.movie_filter_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Related drama', style: TextStyle(color: Colors.white54, fontWeight: FontWeight.w600)),
                    const TextSpan(text: '  ·  ', style: TextStyle(color: Colors.white38)),
                    TextSpan(text: '${p['title']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              _opening
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.chevron_right_rounded, color: Colors.white70, size: 22),
            ]),
          ),
        ),
        // Barre d'avancement collée à la barre de navigation (comme toutes les vidéos)
        if (_player != null && MediaQuery.sizeOf(context).width < 768)
          SizedBox(
            height: 14,
            child: OverflowBox(
              alignment: Alignment.bottomCenter,
              minHeight: 44,
              maxHeight: 44,
              child: SmoothProgressBar(player: _player!),
            ),
          )
        else
          const SizedBox(height: 14),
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

class _FeedPromoCommentsSheet extends StatefulWidget {
  const _FeedPromoCommentsSheet({required this.type, required this.id});
  final String type;
  final int id;

  @override
  State<_FeedPromoCommentsSheet> createState() => _FeedPromoCommentsSheetState();
}

class _FeedPromoCommentsSheetState extends State<_FeedPromoCommentsSheet> {
  final _controller = TextEditingController();
  List<Map<String, dynamic>> _comments = [];
  bool _loading = true;
  bool _sending = false;
  int _added = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final response = await http.get(
        Uri.parse('${AuthService.baseUrl}/feed/${widget.type}/${widget.id}/comments'),
        headers: const {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body) as Map;
        final rows = body['data'];
        if (mounted) setState(() => _comments = [for (final row in (rows is List ? rows : const [])) if (row is Map) Map<String, dynamic>.from(row)]);
      }
    } catch (_) {} finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    final token = SessionManager().authToken;
    if (token == null) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AuthScreen()));
      return;
    }
    setState(() => _sending = true);
    try {
      final response = await http.post(
        Uri.parse('${AuthService.baseUrl}/feed/${widget.type}/${widget.id}/comments'),
        headers: {'Accept': 'application/json', 'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
        body: jsonEncode({'comment': text}),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode == 201 && mounted) {
        final body = jsonDecode(response.body) as Map;
        final comment = Map<String, dynamic>.from(body['comment'] as Map);
        setState(() { _comments.insert(0, comment); _added++; _controller.clear(); });
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Commentaire non envoyé. Réessaie.')));
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Vérifie ta connexion puis réessaie.')));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(child: Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Container(
        height: MediaQuery.sizeOf(context).height * .72,
        decoration: const BoxDecoration(color: Color(0xFF171320), borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        child: Column(children: [
          const SizedBox(height: 10),
          Container(width: 38, height: 4, decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(4))),
          Padding(padding: const EdgeInsets.fromLTRB(16, 10, 8, 10), child: Row(children: [
            Expanded(child: Text('Commentaires · ${_comments.length}', style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800))),
            IconButton(onPressed: () => Navigator.of(context).pop(_added), icon: const Icon(Icons.close_rounded, color: Colors.white70)),
          ])),
          Expanded(child: _loading ? const Center(child: CircularProgressIndicator()) : _comments.isEmpty
            ? const Center(child: Text('Aucun commentaire pour le moment', style: TextStyle(color: Colors.white60)))
            : ListView.separated(padding: const EdgeInsets.symmetric(horizontal: 16), itemCount: _comments.length, separatorBuilder: (_, __) => const SizedBox(height: 14), itemBuilder: (context, index) {
                final item = _comments[index];
                final user = item['user'] is Map ? item['user'] as Map : const {};
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const CircleAvatar(radius: 17, child: Icon(Icons.person_outline, size: 18)),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${user['name'] ?? 'Utilisateur'}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text('${item['comment'] ?? ''}', style: const TextStyle(color: Colors.white70)),
                  ])),
                ]);
              })),
          Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 12), child: Row(children: [
            Expanded(child: TextField(controller: _controller, minLines: 1, maxLines: 4, style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: 'Écrire un commentaire…', hintStyle: const TextStyle(color: Colors.white54), filled: true, fillColor: Colors.white10, contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none)))),
            const SizedBox(width: 8),
            IconButton.filled(onPressed: _sending ? null : _send, icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded)),
          ])),
        ]),
      ),
    ));
  }
}
