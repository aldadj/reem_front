import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'smooth_progress_bar.dart';
import '../widgets/story_ring.dart';
import '../utils/platform_helper.dart';
import '../theme/reem_theme.dart';
import 'video_actions_sheet.dart';
import '../services/app_settings.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import '../services/session_manager.dart';
import '../services/feed_events_service.dart';
import '../services/auth_service.dart';
import '../services/video_interaction_store.dart';
import '../services/user_service.dart';
import '../services/video_playback_coordinator.dart';
import '../services/video_preloader.dart';
import '../utils/video_url.dart';
import '../screens/auth_screen.dart';
import '../screens/chat_screen.dart';
import '../screens/profile_screen.dart';
import '../models/video.dart'
    as app_models; // On ajoute l'alias "app_models" ici
import 'reem_nav_bar.dart';
import 'video_comments_panel.dart';
import 'reem_polish.dart';
import '../services/live_service.dart';
import '../screens/live_screens.dart' show openLive;
import '../services/reem_audio.dart';
import '../services/pending_sound.dart';
import '../screens/upload_screen.dart';
import '../screens/economy_screens.dart' show showGiftSheet;
import 'music_library_sheet.dart' show PickedSound;
import '../services/discover_service.dart';
import '../services/music_library_service.dart';
import '../models/music_models.dart' show MusicException;
import '../screens/hashtag_screen.dart';
import 'video_poll.dart';
import '../screens/duo_screen.dart';

class VideoPlayerItem extends StatefulWidget {
  final app_models.Video video;
  final ValueNotifier<bool> feedVisible;
  final ValueNotifier<int>? visibleVideoIndex;
  final int? itemIndex;
  final VoidCallback? onAutoNext;
  final bool showBackButton;

  /// Ouvre directement les commentaires (depuis une notification)
  final bool openCommentsOnStart;
  final int? highlightCommentId;

  /// true pour les vidéos du fil : elles respectent le réglage « Lecture automatique »
  final bool isFeedItem;

  /// Glisser l'écran vers la gauche ouvre le profil de l'auteur
  final bool swipeLeftToProfile;

  /// Glisser vers la droite (utilisé par le fil pour revenir à l'onglet précédent)
  final VoidCallback? onSwipeRight;

  /// Adresses des vidéos suivantes (jusqu'à 4) : téléchargées en arrière-plan
  final List<String> preloadUrls;

  /// Flèches « ‹ › » affichées sur ordinateur : vidéo précédente / suivante.
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  const VideoPlayerItem({
    Key? key,
    required this.video,
    required this.feedVisible,
    this.visibleVideoIndex,
    this.itemIndex,
    this.onAutoNext,
    this.showBackButton = true,
    this.openCommentsOnStart = false,
    this.highlightCommentId,
    this.isFeedItem = false,
    this.swipeLeftToProfile = true,
    this.onSwipeRight,
    this.preloadUrls = const [],
    this.onPrevious,
    this.onNext,
  }) : super(key: key);

  @override
  State<VideoPlayerItem> createState() => _VideoPlayerItemState();
}

class _VideoPlayerItemState extends State<VideoPlayerItem>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Player player;
  late final VideoController controller;
  final Object _playerId = Object();

  // Sur le web, le mode muet automatique est géré dans web/index.html
  // (voir le script d'autoplay) : ici on garde toujours le volume normal.
  bool _userPaused = false; // l'utilisateur a mis cette vidéo en pause lui-même
  double get _effectiveVolume => ReemAudio.muted.value ? 0 : _volume;

  // Sous-titres et lecture rapide
  List<SubtitleCue> _cues = [];
  String _subsStatus = 'idle'; // idle | loading | ready | unavailable
  bool _fast = false;
  double _rateBeforeFast = 1.0;

  // État local pour TikTok feel
  bool _isLiked = false;
  bool _isFavorited = false;
  bool _isPlaying = false;
  bool _showCommentsPanel = false;
  bool _autoScroll = AppSettings.instance.autoNext;
  bool _showVolumeSlider = false;
  bool _captionsOn =
      false; // bouton « CC » : affiche la légende (description) sur la vidéo
  bool _isDownloading = false;
  double _playbackRate = 1.0;
  double _volume = 100.0;
  Duration _lastPositionUiUpdate = Duration.zero;
  String? _loadedUrl;
  String? _openingUrl;
  bool _manualPlayRequested = false;
  bool _playbackActivationInFlight = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  late int _likesCount;
  late int _commentsCount;
  bool _isReposted = false;
  bool _repostBusy = false; // un repartage est en cours d'envoi
  late int _repostsCount;
  Timer? _playWatchdog;
  bool _viewSent = false; // la vue de cette vidéo est déjà comptée
  // Mesure du temps réellement regardé (alimente l'algorithme : qualité de la vidéo + goûts de la personne)
  int _watchedMs = 0;
  Duration _lastWatchPos = Duration.zero;
  bool _shownToUser = false;

  int _replays = 0;

  void _flushWatch() {
    if (!widget.isFeedItem || !_shownToUser) return;
    final duration = _duration.inMilliseconds;
    final watched = _watchedMs;
    final replays = _replays;
    _watchedMs = 0;
    _replays = 0;
    _shownToUser = false;
    if (duration <= 0) return;
    // mis en file puis envoyé par lots : la lecture n'attend jamais le réseau
    FeedEvents.watch(
      widget.video.id,
      watchedMs: watched,
      durationMs: duration,
      replays: replays,
    );
  }

  final SessionManager _sessionManager = SessionManager();

  // Animation du coeur au centre
  late final AnimationController _heartController;
  late final Animation<double> _heartAnimation;
  bool _showHeart = false;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<Duration>? _durationSubscription;
  StreamSubscription<bool>? _playingSubscription;
  StreamSubscription<bool>? _bufferingSubscription;
  bool _buffering = false;
  StreamSubscription<bool>? _completedSubscription;

  @override
  void initState() {
    super.initState();
    FeedEvents.init();
    _showCommentsPanel = widget.openCommentsOnStart;
    WidgetsBinding.instance.addObserver(this);
    player = Player();
    controller = VideoController(player);
    VideoPlaybackCoordinator.register(_playerId, player.pause);

    widget.feedVisible.addListener(_handleFeedVisibleChanged);
    widget.visibleVideoIndex?.addListener(_handleFeedVisibleChanged);
    ReemAudio.muted.addListener(_applyMute);
    ReemAudio.subtitles.addListener(_onSubtitlesToggled);
    // Filet anti-blocage : si la vidéo visible ne joue pas alors qu'on ne l'a pas mise en pause,
    // on relance la lecture (cas des défilements rapides où un « play » se perdait).
    _playWatchdog = Timer.periodic(const Duration(milliseconds: 1400), (_) {
      if (!mounted || !_appActive) return;
      // Une ouverture réseau peut échouer ou rester en attente. Tant que la
      // page est visible, on retente l'ouverture au lieu de laisser une vidéo
      // bloquée définitivement sur son poster.
      if (_shouldPlay &&
          !_userPaused &&
          _loadedUrl != widget.video.videoUrl &&
          _openingUrl == null) {
        _openVideo(widget.video.videoUrl);
        return;
      }
      if (_shouldPlay &&
          !_userPaused &&
          !_isPlaying &&
          _duration > Duration.zero &&
          _loadedUrl == widget.video.videoUrl) {
        _activatePlayback();
      }
    });
    _positionSubscription = player.stream.position.listen((position) {
      // Mobile : la barre d'avancement se dessine seule (plus de reconstruction de toute la vidéo à chaque image)
      _position = position;
      if (mounted &&
          MediaQuery.sizeOf(context).width >= 768 &&
          (position - _lastPositionUiUpdate).abs() >=
              const Duration(milliseconds: 250)) {
        _lastPositionUiUpdate = position;
        setState(() {});
      }
      // Temps réellement regardé : on cumule l'avance de la lecture (un retour en boucle ne compte pas en négatif)
      if (_isPlaying) {
        final delta = position - _lastWatchPos;
        if (delta > Duration.zero && delta < const Duration(seconds: 2))
          _watchedMs += delta.inMilliseconds;
        _shownToUser = true;
      }
      // Relecture : la lecture repart du début après avoir presque fini
      if (_duration > Duration.zero &&
          _lastWatchPos > _duration * 0.8 &&
          position < _duration * 0.2)
        _replays++;
      _lastWatchPos = position;
      // Une vue est comptée après 2 secondes de lecture réelle
      if (!_viewSent && _isPlaying && position >= const Duration(seconds: 2)) {
        _viewSent = true;
        _recordView();
      }
    });
    _durationSubscription = player.stream.duration.listen((duration) {
      if (!mounted) return;
      setState(() => _duration = duration);
      // Filet de sécurité : la vidéo est chargée, elle doit jouer si elle est visible.
      if (duration > Duration.zero &&
          _shouldPlay &&
          !_isPlaying &&
          !_userPaused) {
        _activatePlayback();
      }
    });
    _playingSubscription = player.stream.playing.listen((playing) {
      if (mounted) setState(() => _isPlaying = playing);
    });
    _bufferingSubscription = player.stream.buffering.listen((b) {
      if (mounted) setState(() => _buffering = b);
    });
    _completedSubscription = player.stream.completed.listen((completed) {
      if (completed && _autoScroll && widget.onAutoNext != null) {
        widget.onAutoNext!();
      }
    });

    _isLiked = widget.video.isLiked;
    _isFavorited = widget.video.isFavorited;
    _likesCount = widget.video.likesCount;
    _commentsCount = widget.video.commentsCount;
    _isReposted = widget.video.isReposted;
    _repostsCount = widget.video.repostsCount;
    _applyStoredInteraction();

    // PageView garde des cartes voisines en mémoire : ne démarre un décodeur
    // que pour la page visible.
    if (_isCurrentPage) _openVideo(widget.video.videoUrl);

    // Initialisation de l'animation du coeur
    _heartController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _heartAnimation = CurvedAnimation(
      parent: _heartController,
      curve: Curves.elasticOut,
    );
  }

  @override
  void didUpdateWidget(covariant VideoPlayerItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.feedVisible != widget.feedVisible) {
      oldWidget.feedVisible.removeListener(_handleFeedVisibleChanged);
      widget.feedVisible.addListener(_handleFeedVisibleChanged);
    }
    if (oldWidget.visibleVideoIndex != widget.visibleVideoIndex) {
      oldWidget.visibleVideoIndex?.removeListener(_handleFeedVisibleChanged);
      widget.visibleVideoIndex?.addListener(_handleFeedVisibleChanged);
    }
    if (oldWidget.video.id != widget.video.id ||
        oldWidget.video.videoUrl != widget.video.videoUrl) {
      _loadedUrl = null;
      _openingUrl = null;
      _isLiked = widget.video.isLiked;
      _isFavorited = widget.video.isFavorited;
      _likesCount = widget.video.likesCount;
      _commentsCount = widget.video.commentsCount;
      _isReposted = widget.video.isReposted;
      _repostsCount = widget.video.repostsCount;
      _viewSent = false;
      _applyStoredInteraction();
      if (_isCurrentPage) _openVideo(widget.video.videoUrl);
    } else if (oldWidget.feedVisible != widget.feedVisible ||
        oldWidget.visibleVideoIndex != widget.visibleVideoIndex) {
      _handleFeedVisibleChanged();
    }
  }

  // Faux dès que cet écran est recouvert par un autre (caméra, profil, éditeur…) ou masqué par un autre onglet :
  // la vidéo se met alors en pause et aucun son ne sort.
  bool _routeActive = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.of(context);
    if (active == _routeActive) return;
    _routeActive = active;
    _handleFeedVisibleChanged();
  }

  bool get _isCurrentPage =>
      _routeActive &&
      widget.feedVisible.value &&
      (widget.visibleVideoIndex == null ||
          widget.itemIndex == widget.visibleVideoIndex!.value);

  bool get _shouldPlay =>
      _isCurrentPage &&
      (!widget.isFeedItem ||
          AppSettings.instance.autoplay ||
          _manualPlayRequested);

  // Adresse d'origine quand la version légère est utilisée (pour y revenir si elle ne se lit pas)
  String? _optimizedOriginal;
  StreamSubscription<String>? _errorSub;

  void _onPlayerError(String _) {
    final original = _optimizedOriginal;
    if (original == null || !mounted) return;
    _optimizedOriginal = null;
    if (_isCurrentPage) {
      player.open(Media(original), play: _shouldPlay && !_userPaused);
    }
  }

  Future<void> _openVideo(String url) async {
    if (_loadedUrl == url || _openingUrl == url) return;
    _openingUrl = url;
    final playUrl = optimizedVideoUrl(url);
    _optimizedOriginal = playUrl != url ? url : null;
    _errorSub ??= player.stream.error.listen(_onPlayerError);
    try {
      await player.setPlaylistMode(PlaylistMode.single);
      await player.setVolume(_effectiveVolume);
      // Ouvrir en lecture réduit le délai entre la préparation du média et
      // l'image/son de départ. Le coordinateur garde une seule lecture active.
      await VideoPlaybackCoordinator.activate(_playerId, () async {
        if (!mounted || !_appActive || !_shouldPlay || _userPaused) return;
        await player.open(
          Media(VideoPreloader.cachedPath(playUrl) ?? playUrl),
          play: true,
        );
      });
    } catch (e) {
      if (_openingUrl == url) _openingUrl = null;
      debugPrint('[Reem autoplay] ouverture impossible ($url) : $e');
      return;
    }
    if (!mounted || _openingUrl != url) return;
    _loadedUrl = url;
    _openingUrl = null;
    // Dès que cette vidéo est lancée, on prépare les suivantes
    if (_isCurrentPage && widget.preloadUrls.isNotEmpty) {
      VideoPreloader.preload(widget.preloadUrls);
    }
    // Certains lecteurs ne démarrent pas malgré play:true (notamment après
    // une reprise d'application ou un refus d'autoplay du navigateur).
    if (_shouldPlay && !_userPaused && !_isPlaying) {
      await _activatePlayback();
    }
  }

  // Faux quand l'application est en arrière-plan : plus aucune lecture ne doit démarrer
  bool _appActive = true;

  Future<void> _activatePlayback() async {
    if (!_appActive ||
        !_shouldPlay ||
        _loadedUrl != widget.video.videoUrl ||
        _playbackActivationInFlight) return;
    _playbackActivationInFlight = true;
    try {
      await VideoPlaybackCoordinator.activate(_playerId, () async {
        if (!_appActive || !_shouldPlay || _userPaused) return;
        await player.setVolume(_effectiveVolume);
        await player.play();
      });
    } finally {
      _playbackActivationInFlight = false;
    }
  }

  Future<void> _togglePlayback() async {
    if (_isPlaying) {
      _userPaused = true;
      _manualPlayRequested = false;
      await player.pause();
      await VideoPlaybackCoordinator.deactivate(_playerId);
    } else {
      _userPaused = false;
      _manualPlayRequested = true;
      if (_loadedUrl != widget.video.videoUrl) {
        await _openVideo(widget.video.videoUrl);
      } else {
        await _activatePlayback();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed) {
      _flushWatch();
      FeedEvents.flush();
      _appActive = false;
      if (_loadedUrl != null) player.pause();
    } else {
      _appActive = true;
      if (_isCurrentPage && _loadedUrl != widget.video.videoUrl) {
        _openVideo(widget.video.videoUrl);
      } else if (_shouldPlay && !_userPaused) {
        _activatePlayback();
      } else if (_loadedUrl != null) {
        player.pause();
      }
    }
  }

  void _handleFeedVisibleChanged() {
    if (!mounted) return;
    if (_isCurrentPage) {
      if (_loadedUrl != widget.video.videoUrl) {
        _openVideo(widget.video.videoUrl);
      } else if (_shouldPlay && !_userPaused) {
        _activatePlayback();
      }
      // On regarde cette vidéo : les 3 suivantes se chargent d'avance
      if (widget.preloadUrls.isNotEmpty)
        VideoPreloader.preload(widget.preloadUrls);
      if (ReemAudio.subtitles.value) _loadSubtitles();
    } else {
      // On quitte cette vidéo : on envoie le temps regardé
      _flushWatch();
      // Quand on revient sur cette vidéo plus tard, une nouvelle vue pourra être comptée
      _viewSent = false;
      _manualPlayRequested = false;
      _userPaused =
          false; // quand on revient sur cette vidéo, elle repart seule
      if (_loadedUrl != null || _openingUrl != null) player.pause().then(
        (_) => VideoPlaybackCoordinator.deactivate(_playerId),
      );
    }
  }

  void _applyMute() {
    if (_loadedUrl == null && _openingUrl == null) return;
    player.setVolume(_effectiveVolume);
    if (mounted) setState(() {});
  }

  void _onSubtitlesToggled() {
    if (!_isCurrentPage) return;
    if (mounted) setState(() {});
    if (ReemAudio.subtitles.value && _shouldPlay) _loadSubtitles();
  }

  Future<void> _loadSubtitles() async {
    if (_subsStatus == 'loading' || _subsStatus == 'ready') return;
    setState(() => _subsStatus = 'loading');
    final result = await DiscoverService.subtitles(widget.video.id);
    if (!mounted) return;
    setState(() {
      _cues = result.cues;
      _subsStatus = result.status == 'ready' && result.cues.isNotEmpty
          ? 'ready'
          : 'unavailable';
    });
    if (_subsStatus == 'unavailable' && ReemAudio.subtitles.value) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Sous-titres indisponibles pour cette vidéo.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  String? get _currentSubtitle {
    if (!ReemAudio.subtitles.value || _cues.isEmpty) return null;
    final t = _position.inMilliseconds / 1000.0;
    for (final cue in _cues) {
      if (t >= cue.start && t <= cue.end + 0.2) return cue.text;
    }
    return null;
  }

  // Appui long à droite de l'écran : lecture x2 tant qu'on maintient
  void _startFast() {
    if (_fast) return;
    HapticFeedback.mediumImpact();
    _rateBeforeFast = _playbackRate;
    setState(() => _fast = true);
    player.setRate(2.0);
  }

  void _stopFast() {
    if (!_fast) return;
    setState(() => _fast = false);
    player.setRate(_rateBeforeFast);
  }

  // Disque qui tourne : refaire une vidéo avec le son de celle-ci
  Future<void> _useThisSound() async {
    HapticFeedback.selectionClick();
    if (!_sessionManager.isAuthenticated) {
      _goToAuth();
      return;
    }
    // Vidéo faite avec un morceau REEM MUSIC : on réutilise ce morceau (si sa licence est toujours valide)
    if (widget.video.musicTrackId != null) {
      await _useMusicTrack(widget.video.musicTrackId!);
      return;
    }
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          12 + MediaQuery.paddingOf(sheetContext).bottom,
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          decoration: BoxDecoration(
            color: const Color(0xFF17131F),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: Colors.white.withValues(alpha: .1)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white38,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        colors: [Color(0xFF9B5CFF), Color(0xFFFF4F91)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF9B5CFF).withValues(alpha: .3),
                          blurRadius: 18,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.graphic_eq_rounded,
                      color: Colors.white,
                      size: 29,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Créer avec ce son',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Son original · @${widget.video.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Le son se prépare pendant que tu filmes. Il sera ajouté à ta vidéo au montage.',
                  style: TextStyle(
                    color: Colors.white60,
                    height: 1.4,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF8F55FF),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(sheetContext, true),
                  icon: const Icon(Icons.videocam_rounded),
                  label: const Text('Ouvrir la caméra'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (go != true || !mounted) return;

    PendingSound.set(
      PickedSound(
        bytes: Uint8List(0),
        fileName: 'son_${widget.video.id}.mp4',
        title: 'Son original · @${widget.video.username}',
        sourceUrl: widget.video.videoUrl,
      ),
    );
    final wasVisible = widget.feedVisible.value;
    widget.feedVisible.value = false;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const UploadScreen()),
    );
    PendingSound.clear();
    if (mounted && wasVisible) widget.feedVisible.value = true;
  }

  /// « Utiliser ce son » pour une vidéo qui porte un morceau REEM MUSIC.
  Future<void> _useMusicTrack(int trackId) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final service = MusicLibraryService();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: Color(0xFF8F55FF)),
      ),
    );
    PickedSound? sound;
    String? problem;
    try {
      // Revérifie la licence : un morceau retiré ou expiré répond « plus disponible »
      final track = await service.track(trackId);
      final bytes = await service.downloadAudio(track);
      sound = PickedSound(
        bytes: bytes,
        fileName: 'reem_son_${track.id}.mp3',
        title: '${track.title} · ${track.artistName}',
        trackId: track.id,
        artistName: track.artistName,
        coverUrl: track.cover,
        startMs: widget.video.musicStartMs,
        endMs: widget.video.musicEndMs,
        durationMs: track.duration * 1000,
        waveform: track.waveform,
      );
    } on MusicException catch (e) {
      problem = e.gone ? "Ce son n'est plus disponible." : e.message;
    } catch (_) {
      problem = 'Impossible de récupérer ce son.';
    }
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // ferme le chargement
    if (sound == null) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(problem ?? 'Son indisponible.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    PendingSound.set(sound);
    final wasVisible = widget.feedVisible.value;
    widget.feedVisible.value = false;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const UploadScreen()),
    );
    PendingSound.clear();
    if (mounted && wasVisible) widget.feedVisible.value = true;
  }

  void _openHashtag(String tag) {
    final wasVisible = widget.feedVisible.value;
    widget.feedVisible.value = false;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => HashtagScreen(tag: tag)),
    ).then((_) {
      if (mounted && wasVisible) widget.feedVisible.value = true;
    });
  }

  void _toggleCommentsPanel() {
    // La barre du bas reste en place : la fenêtre des commentaires s'ouvre juste au-dessus d'elle
    setState(() => _showCommentsPanel = !_showCommentsPanel);
  }

  /// Espace gardé en bas pour que légende et boutons restent au-dessus de la barre flottante.
  /// La barre du bas est maintenant posée sous la vidéo (elle ne la recouvre plus) : aucun espace à garder.
  // La barre flotte sur la vidéo : on remonte les textes et boutons d'autant
  double get _navInset => MediaQuery.paddingOf(context).bottom;

  Future<void> _downloadVideo() async {
    if (_isDownloading) return;
    setState(() => _isDownloading = true);
    try {
      final response = await http.get(Uri.parse(widget.video.videoUrl));
      if (response.statusCode != 200)
        throw Exception('Téléchargement impossible.');
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Enregistrer la vidéo',
        fileName: 'reem_video_${widget.video.id}.mp4',
        type: FileType.video,
        bytes: response.bodyBytes,
      );
      if (!mounted) return;
      if (savedPath != null ||
          kIsWeb ||
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Vidéo téléchargée.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur de téléchargement : $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  // Appui long sur la vidéo (mobile) ou bouton Partager : menu qui remonte du bas
  void _showMobilePlaybackSettings() => _showVideoActions();

  void _showVideoActions() {
    showVideoActionsSheet(
      context,
      video: widget.video,
      playbackRate: _playbackRate,
      onRate: (rate) {
        setState(() => _playbackRate = rate);
        player.setRate(rate);
      },
      autoNext: _autoScroll,
      onAutoNext: (value) {
        setState(() => _autoScroll = value);
        // La préférence est enregistrée pour les prochaines vidéos
        AppSettings.instance.update(
          () => AppSettings.instance.autoNext = value,
        );
      },
      isFavorited: () => _isFavorited,
      onToggleFavorite: _toggleFavorite,
      volume: _volume,
      onVolume: (value) {
        setState(() => _volume = value);
        player.setVolume(_effectiveVolume);
      },
      onDownload: _isDownloading ? null : _downloadVideo,
    );
  }

  String _formatPlaybackTime(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  void _toggleMute() {
    setState(() => _volume = _volume == 0 ? 100 : 0);
    player.setVolume(_effectiveVolume);
  }

  Widget _barIcon(
    IconData icon,
    String tip,
    VoidCallback? onTap, {
    bool active = false,
  }) {
    return Tooltip(
      message: tip,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(
            icon,
            size: 20,
            color: active ? ReemColors.primary : Colors.white,
          ),
        ),
      ),
    );
  }

  /// Barre de lecture (PC) : ligne de progression + pause, temps, défilement auto, vitesse, CC, volume, « ... »
  Widget _buildPlaybackBar() {
    final durationMs = _duration.inMilliseconds;
    final positionMs = _position.inMilliseconds.clamp(
      0,
      durationMs > 0 ? durationMs : 0,
    );
    final rateLabel = switch (_playbackRate) {
      0.75 => '0.75x',
      1.25 => '1.25x',
      1.5 => '1.5x',
      2.0 => '2.0x',
      _ => '1.0x',
    };
    const white = TextStyle(
      color: Colors.white,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xAA000000)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 18,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: SliderComponentShape.noOverlay,
                activeTrackColor: ReemColors.primary,
                inactiveTrackColor: Colors.white30,
                thumbColor: Colors.white,
              ),
              child: Slider(
                min: 0,
                max: durationMs > 0 ? durationMs.toDouble() : 1,
                value: positionMs.toDouble(),
                onChanged: durationMs <= 0
                    ? null
                    : (value) =>
                          player.seek(Duration(milliseconds: value.round())),
              ),
            ),
          ),
          Row(
            children: [
              _barIcon(
                _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                _isPlaying ? 'Pause' : 'Lecture',
                _togglePlayback,
              ),
              const SizedBox(width: 4),
              Text(
                '${_formatPlaybackTime(_position)} / ${_formatPlaybackTime(_duration)}',
                style: white,
              ),
              const Spacer(),
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Défilement automatique', style: white),
                      Transform.scale(
                        scale: 0.72,
                        child: Switch(
                          value: _autoScroll,
                          activeTrackColor: ReemColors.primary,
                          activeColor: Colors.white,
                          onChanged: (value) {
                            setState(() => _autoScroll = value);
                            AppSettings.instance.update(
                              () => AppSettings.instance.autoNext = value,
                            );
                          },
                        ),
                      ),
                      PopupMenuButton<double>(
                        tooltip: 'Vitesse de lecture',
                        initialValue: _playbackRate,
                        onSelected: (value) {
                          setState(() => _playbackRate = value);
                          player.setRate(value);
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(value: 0.75, child: Text('0.75x')),
                          PopupMenuItem(
                            value: 1.0,
                            child: Text('1.0x · Normal'),
                          ),
                          PopupMenuItem(value: 1.25, child: Text('1.25x')),
                          PopupMenuItem(value: 1.5, child: Text('1.5x')),
                          PopupMenuItem(value: 2.0, child: Text('2.0x')),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Text(rateLabel, style: white),
                        ),
                      ),
                      _barIcon(
                        _captionsOn
                            ? Icons.closed_caption_rounded
                            : Icons.closed_caption_off_rounded,
                        _captionsOn
                            ? 'Masquer la légende'
                            : 'Afficher la légende',
                        () => setState(() => _captionsOn = !_captionsOn),
                        active: _captionsOn,
                      ),
                      MouseRegion(
                        onEnter: (_) =>
                            setState(() => _showVolumeSlider = true),
                        onExit: (_) =>
                            setState(() => _showVolumeSlider = false),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedSize(
                              duration: const Duration(milliseconds: 160),
                              child: _showVolumeSlider
                                  ? SizedBox(
                                      width: 84,
                                      child: SliderTheme(
                                        data: SliderTheme.of(context).copyWith(
                                          trackHeight: 3,
                                          thumbShape:
                                              const RoundSliderThumbShape(
                                                enabledThumbRadius: 5,
                                              ),
                                          overlayShape:
                                              SliderComponentShape.noOverlay,
                                          activeTrackColor: Colors.white,
                                          inactiveTrackColor: Colors.white30,
                                          thumbColor: Colors.white,
                                        ),
                                        child: Slider(
                                          min: 0,
                                          max: 100,
                                          value: _volume,
                                          onChanged: (value) {
                                            setState(() => _volume = value);
                                            player.setVolume(_effectiveVolume);
                                          },
                                        ),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            _barIcon(
                              _volume == 0
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              _volume == 0 ? 'Activer le son' : 'Couper le son',
                              _toggleMute,
                            ),
                          ],
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Plus d’options',
                        color: const Color(0xFF1F1F23),
                        icon: const Icon(
                          Icons.more_horiz_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                        onSelected: (v) async {
                          switch (v) {
                            case 'download':
                              if (!_isDownloading) _downloadVideo();
                              break;
                            case 'copy':
                              await Clipboard.setData(
                                ClipboardData(
                                  text: videoShareLink(widget.video),
                                ),
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Lien copié')),
                                );
                              }
                              break;
                            case 'fav':
                              _toggleFavorite();
                              break;
                            case 'share':
                              _showVideoActions();
                              break;
                            case 'nointerest':
                              _notInterested(creator: false);
                              break;
                            case 'nocreator':
                              _notInterested(creator: true);
                              break;
                          }
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: 'download',
                            child: _MenuRow(
                              Icons.download_outlined,
                              'Télécharger la vidéo',
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'copy',
                            child: _MenuRow(
                              Icons.link_rounded,
                              'Copier le lien',
                            ),
                          ),
                          PopupMenuItem(
                            value: 'fav',
                            child: _MenuRow(
                              _isFavorited
                                  ? Icons.bookmark_rounded
                                  : Icons.bookmark_border_rounded,
                              _isFavorited
                                  ? 'Retirer des favoris'
                                  : 'Ajouter aux favoris',
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'share',
                            child: _MenuRow(Icons.share_rounded, 'Partager'),
                          ),
                          if (widget.isFeedItem &&
                              widget.video.authorId !=
                                  _sessionManager.currentUser?['id']) ...[
                            const PopupMenuItem(
                              value: 'nointerest',
                              child: _MenuRow(
                                Icons.heart_broken_outlined,
                                'Pas intéressé',
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'nocreator',
                              child: _MenuRow(
                                Icons.person_off_outlined,
                                'Ne plus voir ce créateur',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _notInterested({required bool creator}) async {
    if (!_sessionManager.isAuthenticated) {
      _goToAuth();
      return;
    }
    try {
      final res = await http
          .post(
            Uri.parse('${AuthService.baseUrl}/feed/not-interested'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${_sessionManager.authToken}',
            },
            body: jsonEncode({'video_id': widget.video.id, 'creator': creator}),
          )
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      if (res.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              creator
                  ? 'Tu ne verras plus ce créateur dans Pour toi.'
                  : 'Compris, on t’en montrera moins de ce genre.',
            ),
          ),
        );
        widget.onAutoNext?.call();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Action impossible pour le moment.')),
        );
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Connexion impossible.')));
    }
  }

  // Reprend la dernière valeur connue (like / favori / compteur) de cette vidéo
  void _applyStoredInteraction() {
    final stored = VideoInteractionStore.read(widget.video.id);
    if (stored == null) return;

    _isLiked = stored.liked;
    _isFavorited = stored.favorited;
    _likesCount = stored.likesCount;
  }

  void _saveInteraction(int videoId) {
    VideoInteractionStore.write(
      videoId,
      liked: _isLiked,
      favorited: _isFavorited,
      likesCount: _likesCount,
    );
  }

  Future<void> _toggleLike() async {
    if (!_sessionManager.isAuthenticated) {
      _goToAuth();
      return;
    }

    final videoId = widget.video.id;
    void flip() {
      _isLiked = !_isLiked;
      _likesCount += _isLiked ? 1 : -1;
      if (_likesCount < 0) _likesCount = 0;
    }

    setState(flip);
    _saveInteraction(videoId);

    var success = false;
    String? failure;
    try {
      final response = await http.post(
        Uri.parse("${AuthService.baseUrl}/videos/$videoId/like"),
        headers: {
          'Authorization': 'Bearer ${_sessionManager.authToken}',
          'Accept': 'application/json',
        },
      );
      success = response.statusCode == 200;
      if (!success) failure = 'le serveur répond ${response.statusCode}';
      if (success) {
        try {
          final data = jsonDecode(response.body);
          if (data is Map) {
            // On se cale sur la réponse du serveur
            if (data['liked'] != null) _isLiked = data['liked'] == true;
            if (data['likes_count'] is num) {
              _likesCount = (data['likes_count'] as num).toInt();
            }
            if (mounted) setState(() {});
            _saveInteraction(videoId);
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('Erreur Like: $e');
      failure = 'connexion impossible';
    }

    if (!success) {
      // Rollback si erreur serveur / réseau
      if (mounted) {
        setState(flip);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text('J\'aime non enregistré (${failure ?? 'erreur'}).'),
          ),
        );
      } else {
        flip();
      }
      _saveInteraction(videoId);
    }
  }

  // Envoie la vue au serveur (une fois par vidéo ; le serveur évite aussi les doublons)
  Future<void> _recordView() async {
    try {
      await http.post(
        Uri.parse("${AuthService.baseUrl}/videos/${widget.video.id}/view"),
        headers: {
          'Accept': 'application/json',
          if (_sessionManager.isAuthenticated)
            'Authorization': 'Bearer ${_sessionManager.authToken}',
        },
        body: {'device_id': FeedEvents.deviceId},
      );
    } catch (e) {
      debugPrint('Vue non envoyée : $e');
    }
  }

  Future<void> _toggleRepost() async {
    if (!_sessionManager.isAuthenticated) {
      if (mounted) _goToAuth();
      return;
    }

    if (!mounted || _repostBusy) return;

    final videoId = widget.video.id;
    final currentUserId = _sessionManager.currentUser?['id'];

    if ('${widget.video.authorId}' == '$currentUserId') {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Tu ne peux pas reposter ta propre vidéo.'),
        ),
      );
      return;
    }

    // Récupérer le messenger avant la requête HTTP.
    final messenger = ScaffoldMessenger.maybeOf(context);

    setState(() {
      _repostBusy = true;
      _isReposted = !_isReposted;
      _repostsCount = math.max(0, _repostsCount + (_isReposted ? 1 : -1));
    });

    try {
      final response = await http.post(
        Uri.parse('${AuthService.baseUrl}/videos/$videoId/repost'),
        headers: {
          'Authorization': 'Bearer ${_sessionManager.authToken}',
          'Accept': 'application/json',
        },
      );

      if (!mounted) return;

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        if (data is Map) {
          setState(() {
            if (data['reposted'] != null) {
              _isReposted = data['reposted'] == true;
            }

            if (data['reposts_count'] is num) {
              _repostsCount = (data['reposts_count'] as num).toInt();
            }
          });

          if (_isReposted) {
            messenger?.showSnackBar(
              const SnackBar(
                content: Text('Vidéo repostée ✓'),
                duration: Duration(seconds: 2),
              ),
            );
          }
        }
      } else {
        throw Exception('Repartage refusé (${response.statusCode}).');
      }
    } catch (e) {
      debugPrint('Erreur Repost : $e');

      if (mounted) {
        setState(() {
          _isReposted = !_isReposted;
          _repostsCount = math.max(0, _repostsCount + (_isReposted ? 1 : -1));
        });

        messenger?.showSnackBar(
          const SnackBar(
            content: Text('Impossible de repartager cette vidéo.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _repostBusy = false);
      }
    }
  }

  Future<void> _toggleFavorite() async {
    if (!_sessionManager.isAuthenticated) {
      _goToAuth();
      return;
    }

    final videoId = widget.video.id;
    setState(() => _isFavorited = !_isFavorited);
    _saveInteraction(videoId);

    var success = false;
    try {
      final response = await http.post(
        Uri.parse("${AuthService.baseUrl}/videos/$videoId/favorite"),
        headers: {
          'Authorization': 'Bearer ${_sessionManager.authToken}',
          'Accept': 'application/json',
        },
      );
      success = response.statusCode == 200;
      if (success) {
        try {
          final data = jsonDecode(response.body);
          if (data is Map && data['favorited'] != null) {
            _isFavorited = data['favorited'] == true;
            if (mounted) setState(() {});
            _saveInteraction(videoId);
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint("Erreur Favoris: $e");
    }

    if (!success) {
      if (mounted) {
        setState(() => _isFavorited = !_isFavorited);
      } else {
        _isFavorited = !_isFavorited;
      }
      _saveInteraction(videoId);
    }
  }

  void _openProfile() {
    if (widget.video.authorId == 0) return;
    final wasVisible = widget.feedVisible.value;
    widget.feedVisible.value = false;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProfileScreen(userId: widget.video.authorId),
      ),
    ).then((_) {
      if (mounted && wasVisible) widget.feedVisible.value = true;
    });
  }

  void _showCommentsBottomSheet() {
    final TextEditingController commentController = TextEditingController();
    List<dynamic> comments = [];
    bool isLoadingComments = true;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) {
          // Charger les commentaires au premier affichage
          if (isLoadingComments) {
            http
                .get(
                  Uri.parse(
                    "${AuthService.baseUrl}/videos/${widget.video.id}/comments",
                  ),
                )
                .then((res) {
                  if (res.statusCode == 200) {
                    setModalState(() {
                      comments = jsonDecode(res.body);
                      isLoadingComments = false;
                    });
                  }
                });
          }

          return Container(
            height: MediaQuery.of(context).size.height * 0.7,
            decoration: const BoxDecoration(
              color: Color(0xFF1E1E1E),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Text(
                  "${comments.length} commentaires",
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Divider(color: Colors.white12),
                Expanded(
                  child: isLoadingComments
                      ? const Center(
                          child: CircularProgressIndicator(
                            color: Colors.redAccent,
                          ),
                        )
                      : ListView.builder(
                          itemCount: comments.length,
                          itemBuilder: (context, index) {
                            final c = comments[index];
                            final user = c['user'];
                            String? photoPath = user['profile_photo_path'];

                            // Mapping de l'URL pour l'émulateur Android et le domaine local
                            if (photoPath != null) {
                              if (isAndroidPlatform &&
                                  (photoPath.contains('localhost') ||
                                      photoPath.contains('127.0.0.1'))) {
                                photoPath = photoPath
                                    .replaceAll('localhost', '10.0.2.2')
                                    .replaceAll('127.0.0.1', '10.0.2.2');
                              }
                              if (!photoPath.startsWith('http')) {
                                final domain = AuthService.baseUrl.replaceFirst(
                                  RegExp(r'/api$'),
                                  '',
                                );
                                photoPath =
                                    domain +
                                    (photoPath.startsWith('/') ? '' : '/') +
                                    photoPath;
                              }
                            }

                            final int? commenterId = c['user']?['id'];
                            final bool canReply =
                                commenterId != null &&
                                commenterId !=
                                    _sessionManager.currentUser?['id'];

                            return ListTile(
                              leading: CircleAvatar(
                                backgroundColor: Colors.grey[800],
                                backgroundImage: photoPath != null
                                    ? NetworkImage(photoPath)
                                    : null,
                                child: photoPath == null
                                    ? const Icon(
                                        Icons.person,
                                        color: Colors.white,
                                      )
                                    : null,
                              ),
                              title: Row(
                                children: [
                                  Text(
                                    c['user']['name'],
                                    style: const TextStyle(
                                      color: Colors.grey,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _formatTimeAgo(c['created_at']),
                                    style: const TextStyle(
                                      color: Colors.white38,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                              subtitle: Text(
                                c['comment'],
                                style: const TextStyle(color: Colors.white),
                              ),
                              trailing: canReply
                                  ? IconButton(
                                      icon: const Icon(
                                        Icons.reply,
                                        color: Colors.white70,
                                        size: 20,
                                      ),
                                      onPressed: () {
                                        Navigator.pop(context);
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => ChatScreen(
                                              otherUserId: commenterId,
                                              otherUserName: c['user']['name'],
                                            ),
                                          ),
                                        );
                                      },
                                    )
                                  : null,
                            );
                          },
                        ),
                ),
                Padding(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).viewInsets.bottom,
                    left: 16,
                    right: 16,
                    top: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: commentController,
                          style: const TextStyle(color: Colors.white),
                          decoration: const InputDecoration(
                            hintText: "Ajouter un commentaire...",
                            hintStyle: TextStyle(color: Colors.white54),
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.send, color: Colors.redAccent),
                        onPressed: () async {
                          if (commentController.text.trim().isEmpty) return;
                          if (!_sessionManager.isAuthenticated) {
                            Navigator.pop(context);
                            _goToAuth();
                            return;
                          }

                          final res = await http.post(
                            Uri.parse(
                              "${AuthService.baseUrl}/videos/${widget.video.id}/comments",
                            ),
                            headers: {
                              'Authorization':
                                  'Bearer ${_sessionManager.authToken}',
                              'Content-Type': 'application/json',
                              'Accept': 'application/json',
                            },
                            body: jsonEncode({
                              'comment': commentController.text,
                            }),
                          );

                          if (res.statusCode == 201) {
                            final newComment = jsonDecode(res.body);
                            setModalState(() {
                              comments.insert(0, newComment);
                              commentController.clear();
                            });
                            setState(() {
                              _commentsCount++;
                            });
                          }
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ),
          );
        },
      ),
    );
  }

  String _formatTimeAgo(String? dateString) {
    if (dateString == null) return "";
    try {
      // Laravel renvoie des dates en UTC, DateTime.parse les gère.
      // .toLocal() convertit à l'heure du téléphone de l'utilisateur.
      DateTime dateTime = DateTime.parse(dateString).toLocal();
      Duration diff = DateTime.now().difference(dateTime);

      if (diff.inDays >= 7) {
        return "${dateTime.day}/${dateTime.month}";
      } else if (diff.inDays >= 1) {
        return "Il y a ${diff.inDays} j";
      } else if (diff.inHours >= 1) {
        return "Il y a ${diff.inHours} h";
      } else if (diff.inMinutes >= 1) {
        return "Il y a ${diff.inMinutes} min";
      } else {
        return "À l'instant";
      }
    } catch (e) {
      return "";
    }
  }

  Future<void> _shareVideo() async {
    FeedEvents.share(widget.video.id);
    return _showVideoActions();
  }

  // Fonction pour formater les grands nombres
  String _formatCount(int count) {
    if (count < 1000) {
      return count.toString();
    } else if (count < 1000000) {
      double k = count / 1000.0;
      return '${k.toStringAsFixed(k.truncateToDouble() == k ? 0 : 1)}K';
    } else {
      double m = count / 1000000.0;
      return '${m.toStringAsFixed(m.truncateToDouble() == m ? 0 : 1)}M';
    }
  }

  void _goToAuth() {
    final wasVisible = widget.feedVisible.value;
    widget.feedVisible.value = false;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const AuthScreen()),
    ).then((_) {
      if (mounted && wasVisible) widget.feedVisible.value = true;
    });
  }

  void _handleDoubleTap() {
    // Ajoute un retour haptique (vibration légère) pour simuler l'effet TikTok
    HapticFeedback.mediumImpact();

    // Déclenche l'affichage du coeur au centre
    setState(() => _showHeart = true);
    _heartController.forward(from: 0.0).then((_) {
      // On cache le coeur après un court délai une fois l'animation finie
      Future.delayed(const Duration(milliseconds: 200), () {
        if (mounted) setState(() => _showHeart = false);
      });
    });

    // Like automatique si ce n'est pas déjà fait
    if (!_isLiked) _toggleLike();
  }

  @override
  void dispose() {
    if (widget.isFeedItem && _showCommentsPanel) {
      // On quitte la vidéo commentaires ouverts : la barre doit revenir
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => ReemNavController.hidden.value = false,
      );
    }
    _flushWatch();
    WidgetsBinding.instance.removeObserver(this);
    widget.feedVisible.removeListener(_handleFeedVisibleChanged);
    widget.visibleVideoIndex?.removeListener(_handleFeedVisibleChanged);
    _positionSubscription?.cancel();
    _durationSubscription?.cancel();
    _errorSub?.cancel();
    ReemAudio.muted.removeListener(_applyMute);
    ReemAudio.subtitles.removeListener(_onSubtitlesToggled);
    _playWatchdog?.cancel();
    _bufferingSubscription?.cancel();
    _playingSubscription?.cancel();
    _completedSubscription?.cancel();
    player.pause();
    VideoPlaybackCoordinator.unregister(_playerId);
    player.dispose(); // Très important pour éviter les fuites de mémoire vive
    _heartController.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    // Le clavier s'ouvre / se ferme : on replace la fenêtre des commentaires
    if (mounted && _showCommentsPanel) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset:
          false, // le clavier se pose par-dessus, sans rien pousser
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isTabletOrDesktop = constraints.maxWidth >= 768;
          final commentsPanel = VideoCommentsPanel(
            videoId: widget.video.id,
            highlightCommentId: widget.highlightCommentId,
            onClose: _toggleCommentsPanel,
            videoOwnerId: widget.video.authorId,
            onCountChanged: (count) {
              if (mounted && count != _commentsCount)
                setState(() => _commentsCount = count);
            },
          );

          if (isTabletOrDesktop) {
            return Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Expanded(child: _buildVideoSurface()),
                      _buildPlaybackBar(),
                    ],
                  ),
                ),
                if (_showCommentsPanel)
                  SizedBox(width: 360, child: commentsPanel),
              ],
            );
          }

          // Comme TikTok : la vidéo ne bouge pas quand le clavier s'ouvre. Seule la fenêtre des commentaires
          // monte pour que son champ de saisie soit juste au-dessus du clavier.
          final view = MediaQueryData.fromView(View.of(context));
          final keyboard = view.viewInsets.bottom;
          // Espace sous cette zone (barre du bas) : le clavier ne gêne qu'à partir de là
          const belowGap = 0.0; // la vidéo descend jusqu'au bas de l'écran
          final lift = math.max(0.0, keyboard - belowGap);
          final baseHeight = math.min(
            constraints.maxHeight * 0.9,
            math.max(300.0, constraints.maxHeight * 0.46),
          );
          final panelHeight = lift > 0
              ? (constraints.maxHeight - lift - constraints.maxHeight * 0.30)
                    .clamp(220.0, constraints.maxHeight)
                    .toDouble()
              : baseHeight;
          return Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                bottom: _showCommentsPanel ? baseHeight : 0,
                child: _buildVideoSurface(),
              ),
              if (_showCommentsPanel)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: lift,
                  height: panelHeight,
                  child: commentsPanel,
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildVideoSurface() {
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          // Les commentaires sont ouverts : toucher la vidéo les referme
          onTap: _showCommentsPanel ? _toggleCommentsPanel : _togglePlayback,
          onDoubleTap: _handleDoubleTap,
          onHorizontalDragEnd: (details) {
            final v = details.primaryVelocity ?? 0;
            if (v < -350 && widget.swipeLeftToProfile) {
              _openProfile();
            } else if (v > 350) {
              if (widget.onSwipeRight != null) {
                widget.onSwipeRight!.call();
              } else if (widget.showBackButton) {
                Navigator.maybePop(
                  context,
                ); // retour en glissant vers la droite
              }
            }
          },
          onLongPressStart: (details) {
            final size = MediaQuery.sizeOf(context);
            if (size.width >= 768) return;
            if (details.localPosition.dx > size.width * 0.55) {
              _startFast();
            } else {
              _showMobilePlaybackSettings();
            }
          },
          onLongPressEnd: (_) => _stopFast(),
          onLongPressCancel: _stopFast,
          child: Video(
            controller: controller,
            controls: NoVideoControls,
            fit: _videoFit(),
          ),
        ),
        if (_buffering && _shouldPlay)
          const IgnorePointer(
            child: Center(
              child: SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: Colors.white70,
                ),
              ),
            ),
          ),
        if (!_isPlaying && !_buffering)
          IgnorePointer(
            child: Center(
              child: Icon(
                Icons.play_circle_fill_rounded,
                color: Colors.white.withValues(alpha: 0.62),
                size: 74,
              ),
            ),
          ),
        if (_showHeart)
          IgnorePointer(
            child: Center(
              child: ScaleTransition(
                scale: _heartAnimation,
                child: const Icon(
                  Icons.favorite,
                  color: Colors.white,
                  size: 110,
                ),
              ),
            ),
          ),
        // Sous-titres
        if (_currentSubtitle != null)
          Positioned(
            left: 24,
            right: 80,
            bottom: 150,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _currentSubtitle!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                ),
              ),
            ),
          ),
        // Lecture rapide
        if (_fast)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 60,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(
                        Icons.fast_forward_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Vitesse x2',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (widget.showBackButton)
          Positioned(
            top: 0,
            left: 0,
            child: SafeArea(
              child: IconButton(
                tooltip: 'Retour',
                icon: const Icon(
                  Icons.arrow_back_ios_new_rounded,
                  color: Colors.white,
                ),
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ),
        Positioned(
          left: 16,
          bottom: 20 + _navInset,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.66,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                VideoPoll(key: ValueKey('poll-${widget.video.id}'), videoId: widget.video.id, isOwner: _isOwnVideo),
                if (!_isOwnVideo && SessionManager().isAuthenticated)
                  TextButton.icon(
                    onPressed: () async {
                      // La vidéo du fil se met en pause pendant le duo
                      final route = MaterialPageRoute(builder: (_) => DuoScreen(videoId: widget.video.id, videoUrl: widget.video.videoUrl));
                      await player.pause();
                      if (!context.mounted) return;
                      await Navigator.of(context).push(route);
                      if (mounted) await player.play();
                    },
                    style: TextButton.styleFrom(backgroundColor: Colors.black45, foregroundColor: Colors.white),
                    icon: const Icon(Icons.people_alt_rounded, size: 18),
                    label: const Text('Duo'),
                  ),
                GestureDetector(
                  onTap: _openProfile,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          '@${widget.video.username}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                            shadows: reemTextShadow,
                          ),
                        ),
                      ),
                      UserBadges(
                        verified: widget.video.isAuthorVerified,
                        creator: widget.video.isAuthorCreator,
                      ),
                      // Republier : petit bouton après le @nom
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _toggleRepost,
                        child: Container(
                          margin: const EdgeInsets.only(left: 7),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: _isReposted
                                ? ReemColors.accent
                                : Colors.black.withValues(alpha: 0.38),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _isReposted ? ReemColors.accent : Colors.white.withValues(alpha: 0.55),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.repeat_rounded, color: Colors.white, size: 13),
                              if (_repostsCount > 0) ...[
                                const SizedBox(width: 3),
                                Text(
                                  _formatCount(_repostsCount),
                                  style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.video.title.isNotEmpty ||
                    (widget.video.description ?? '').isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ExpandableCaption(
                    text: widget.video.title,
                    onHashtag: _openHashtag,
                    secondary: widget.video.description != widget.video.title
                        ? widget.video.description
                        : null,
                  ),
                ],
                // REEM MUSIC : titre et artiste du morceau, touche pour l'utiliser
                if ((widget.video.musicTitle ?? '').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _useThisSound,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.music_note_rounded,
                          color: Colors.white,
                          size: 15,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            (widget.video.musicArtist ?? '').isEmpty
                                ? widget.video.musicTitle!
                                : '${widget.video.musicTitle} · ${widget.video.musicArtist}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              shadows: reemTextShadow,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Positioned(
          right: 10,
          bottom: 20 + _navInset,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildAuthorAvatar(),
              SizedBox(height: _compactUi ? 8 : 16),
              _buildActionButton(
                _isLiked
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                _formatCount(_likesCount),
                _isLiked ? ReemColors.like : Colors.white,
                onTap: _toggleLike,
              ),
              _buildActionButton(
                Icons.chat_bubble_rounded,
                _formatCount(_commentsCount),
                Colors.white,
                onTap: _toggleCommentsPanel,
              ),
              _buildActionButton(
                _isFavorited
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_border_rounded,
                'Favoris',
                _isFavorited ? ReemColors.gold : Colors.white,
                onTap: _toggleFavorite,
              ),
              if (widget.video.authorId != 0 &&
                  '${widget.video.authorId}' !=
                      '${SessionManager().currentUser?['id']}')
                _buildActionButton(
                  Icons.card_giftcard_rounded,
                  'Cadeau',
                  ReemColors.gold,
                  onTap: _sendGift,
                ),
              _buildActionButton(
                Icons.share_rounded,
                'Partager',
                Colors.white,
                onTap: _shareVideo,
              ),
              SizedBox(height: _compactUi ? 6 : 10),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _useThisSound,
                child: SpinningDisc(
                  spinning: _isPlaying,
                  size: _compactUi ? 32 : 40,
                ),
              ),
            ],
          ),
        ),
        if (_captionsOn &&
            ((widget.video.description ?? widget.video.title)
                .toString()
                .trim()
                .isNotEmpty))
          Positioned(
            left: 24,
            right: 90,
            bottom: 120,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 420),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    (widget.video.description ?? widget.video.title).toString(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
        // Flèches haut / bas (ordinateur) : au-dessus de la colonne des boutons, comme TikTok web
        if (_compactUi && (widget.onPrevious != null || widget.onNext != null))
          Positioned(
            right: 14,
            top: 0,
            bottom: 20 + _navInset + 318,
            child: Align(alignment: Alignment.center, child: _buildNavArrows()),
          ),
        if (MediaQuery.sizeOf(context).width < 768) _buildProgressLine(),
      ],
    );
  }

  // Vidéo verticale : elle remplit tout l'écran ; sinon elle reste entière
  BoxFit _videoFit() {
    if (MediaQuery.sizeOf(context).width >= 768) return BoxFit.contain;
    final width = player.state.width;
    final height = player.state.height;
    if (width != null && height != null && width > 0 && height > width * 1.2) {
      return BoxFit.cover;
    }
    return BoxFit.contain;
  }

  // Ligne d'avancement fine, sans fond, collée en bas de la vidéo
  // (juste au-dessus des boutons Accueil, Amis...). On peut la toucher ou la faire glisser.
  Widget _buildProgressLine() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: MediaQuery.paddingOf(context).bottom,
      child: SmoothProgressBar(player: player),
    );
  }

  Widget _buildAuthorAvatar() {
    var photo = widget.video.authorProfilePhotoUrl;
    if (photo != null && photo.isNotEmpty && !photo.startsWith('http')) {
      final base = AuthService.baseUrl.replaceFirst(RegExp(r'/api$'), '');
      photo = '$base${photo.startsWith('/') ? '' : '/'}$photo';
    }
    final hasPhoto = photo != null && photo.startsWith('http');
    final initial = widget.video.username.isNotEmpty
        ? widget.video.username[0].toUpperCase()
        : '?';
    final avatar = GestureDetector(
      onTap: _openProfile,
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: ReemColors.gradient,
        ),
        child: CircleAvatar(
          radius: 22,
          backgroundColor: ReemColors.surfaceHigh,
          backgroundImage: hasPhoto ? NetworkImage(photo!) : null,
          child: hasPhoto
              ? null
              : Text(
                  initial,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),
        ),
      ),
    );

    // Petit « + » au bord du rond tant qu'on ne suit pas l'auteur : un toucher suffit pour s'abonner
    final showPlus =
        !_isOwnVideo &&
        !_authorFollowed &&
        LiveRegistry.of(widget.video.authorId) == null;
    return SizedBox(
      width: 52,
      height: 62,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          ValueListenableBuilder<Map<int, LiveInfo>>(
            valueListenable: LiveRegistry.byUser,
            builder: (context, lives, _) {
              final live = widget.video.authorId == 0
                  ? null
                  : lives[widget.video.authorId];
              if (live == null) {
                return StoryRing(
                  userId: widget.video.authorId == 0
                      ? null
                      : widget.video.authorId,
                  child: avatar,
                );
              }
              // La personne est EN DIRECT : anneau rouge + pastille LIVE, un toucher ouvre le live
              return GestureDetector(
                onTap: () => openLive(context, live),
                child: SizedBox(
                  width: 52,
                  height: 58,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.topCenter,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(2.5),
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [ReemColors.like, ReemColors.accent],
                          ),
                        ),
                        child: CircleAvatar(
                          radius: 22,
                          backgroundColor: ReemColors.surfaceHigh,
                          backgroundImage: hasPhoto
                              ? NetworkImage(photo!)
                              : null,
                          child: hasPhoto
                              ? null
                              : Text(
                                  initial,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 18,
                                  ),
                                ),
                        ),
                      ),
                      Positioned(
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: ReemColors.like,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: Colors.white, width: 1.2),
                          ),
                          child: const Text(
                            'LIVE',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          Positioned(
            bottom: 0,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 250),
              opacity: showPlus ? 1 : 0,
              child: IgnorePointer(
                ignoring: !showPlus,
                child: GestureDetector(
                  onTap: _followAuthor,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: ReemColors.like,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: _followBusy
                        ? const Padding(
                            padding: EdgeInsets.all(4),
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.add_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---- Abonnement à l'auteur depuis la vidéo ----

  bool _followBusy = false;

  bool get _authorFollowed =>
      FollowCache.stateOf(widget.video.authorId) ??
      widget.video.isAuthorFollowed;

  bool get _isOwnVideo {
    final me = _sessionManager.currentUser?['id'];
    return me != null && '$me' == '${widget.video.authorId}';
  }

  Future<void> _followAuthor() async {
    if (!_sessionManager.isAuthenticated) {
      _goToAuth();
      return;
    }
    if (_followBusy) return;

    setState(() => _followBusy = true);
    try {
      final result = await UserService().toggleFollow(
        widget.video.authorId,
        _sessionManager.authToken!,
      );
      if (result != null) {
        FollowCache.set(widget.video.authorId, result['following'] == true);
      }
    } catch (_) {}
    if (mounted) setState(() => _followBusy = false);
  }

  /// Sur ordinateur (écran large) les boutons sont plus petits pour tenir en hauteur.
  void _sendGift() {
    final id = int.tryParse('${widget.video.id}');
    if (id == null) return;
    showGiftSheet(
      context,
      targetType: 'video',
      targetId: id,
      onSent: (g) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('${g.emoji} Cadeau envoyé !')));
      },
    );
  }

  bool get _compactUi => MediaQuery.sizeOf(context).width >= 768;

  Widget _buildNavArrows() {
    Widget arrow(IconData icon, VoidCallback? cb, String tip) {
      final on = cb != null;
      return Tooltip(
        message: tip,
        child: Material(
          color: Colors.white.withValues(alpha: on ? 0.16 : 0.08),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: on
                ? () {
                    HapticFeedback.selectionClick();
                    cb();
                  }
                : null,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(
                icon,
                size: 26,
                color: Colors.white.withValues(alpha: on ? 1 : 0.35),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        arrow(
          Icons.keyboard_arrow_up_rounded,
          widget.onPrevious,
          'Vidéo précédente',
        ),
        const SizedBox(height: 12),
        arrow(
          Icons.keyboard_arrow_down_rounded,
          widget.onNext,
          'Vidéo suivante',
        ),
      ],
    );
  }

  Widget _buildActionButton(
    IconData icon,
    String label,
    Color color, {
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: _compactUi ? 3 : 7,
          horizontal: _compactUi ? 4 : 6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: CurvedAnimation(
                  parent: animation,
                  curve: Curves.elasticOut,
                ),
                child: child,
              ),
              child: Icon(
                icon,
                key: ValueKey('$icon-${color.toARGB32()}'),
                color: color,
                size: _compactUi ? 25 : 34,
                shadows: reemTextShadow,
              ),
            ),
            SizedBox(height: _compactUi ? 1 : 3),
            Text(
              label,
              style: TextStyle(
                color: Colors.white,
                fontSize: _compactUi ? 10.5 : 12.5,
                fontWeight: FontWeight.w600,
                shadows: reemTextShadow,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.icon, this.label);
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 19, color: Colors.white),
      const SizedBox(width: 12),
      Text(label, style: const TextStyle(color: Colors.white, fontSize: 14)),
    ],
  );
}
