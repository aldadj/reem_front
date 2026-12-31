import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../utils/platform_helper.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import '../services/app_settings.dart';
import 'settings_screen.dart';
import 'profile_screen.dart';
import 'package:http/http.dart' as http;
// import 'package:image_picker/image_picker.dart'; // Commenté pour désactiver la sélection d'image
import '../services/session_manager.dart';
import '../services/auth_service.dart';
import '../widgets/video_player_item.dart';
import '../widgets/video_thumbnail.dart';
import '../widgets/video_search_dialog.dart';
import 'search_screen.dart';
import '../models/video.dart' as app_models;
import 'upload_screen.dart';
import 'reem_music_screen.dart';
import 'auth_screen.dart';
import 'login_screen.dart';
import 'messages_screen.dart';
import '../services/inbox_service.dart';
import '../services/live_service.dart';
import 'live_screens.dart';
import 'mini_dramas_screen.dart';
import '../services/feed_promo_service.dart';
import '../services/deep_link_service.dart';
import '../widgets/feed_promo_item.dart';
import 'tools_screens.dart';
import 'economy_screens.dart';
import 'market_screens.dart';

import 'story_viewer_screen.dart';
import '../services/story_service.dart';
import '../widgets/story_bar.dart';
import '../widgets/feed_stories_header.dart';
import '../services/story_registry.dart';
import '../services/push_service.dart';
import '../widgets/reem_nav_bar.dart';
import 'trending_screen.dart';
import 'challenge_screen.dart';
import '../widgets/upload_status_chip.dart';
import 'video_viewer_screen.dart';
import '../services/upload_tasks.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  List<dynamic> _videos = [];
  Map<String, dynamic>?
  _sharedVideo; // vidéo ouverte depuis un lien partagé (https://…/?v=ID)
  List<Map<String, dynamic>> _promos =
      []; // articles à vendre + 1er épisode des mini-dramas
  List<dynamic> _friendsVideos = [];
  List<dynamic> _followingVideos = []; // vidéos des comptes que je suis
  List<dynamic> _exploreVideos = [];
  List<dynamic> _userVideos = [];
  List<StoryGroup> _storyGroups = [];
  bool _isLoading = true;
  bool _isLoadingExplore = false;
  bool _isLoadingUserVideos = false;
  bool _isUpdatingPhoto = false;
  int _currentIndex = 0;
  int _profileTabIndex = 0;
  int _currentBottomIndex = 0;
  bool _hasOpenedMessages = false;
  bool _hasOpenedProfile = false;
  final ValueNotifier<int> _messagesRefreshSignal = ValueNotifier<int>(0);
  int _profileReloadVersion = 0;
  int _desktopSection = 0;
  int _mobileFeedTabIndex = 2;
  bool _isDesktopMenuOpen = false;
  bool _isSidebarCollapsed = false;

  /// Fenêtre latérale ouverte à côté du menu (ordinateur) : 'following' | 'more' | null
  String? _desktopPanel;
  int _unreadMessagesCount = 0;
  List<Map<String, dynamic>> _followedUsers = [];

  // Le mode clair / sombre est global (Paramètres) : on le lit depuis le thème
  bool get _isDarkMode => Theme.of(context).brightness == Brightness.dark;
  bool _isEnglish = false;
  int _unreadNotificationsCount = 0;
  List<String> get _recentSearches => AppSettings.instance.recentSearches;
  final PageController _feedPageController = PageController();
  late PageController _mobileTabsController;
  bool _tabsControllerAuth = false;
  final List<PageController> _mobileVideoControllers = [
    PageController(),
    PageController(),
    PageController(),
    PageController(),
  ];
  final List<int> _mobileVideoIndices = [0, 0, 0, 0];
  final List<ValueNotifier<bool>> _mobileTabVisibility = [
    ValueNotifier<bool>(false),
    ValueNotifier<bool>(false),
    ValueNotifier<bool>(true),
    ValueNotifier<bool>(false),
  ];
  final ValueNotifier<int> _visibleVideoIndex = ValueNotifier<int>(0);
  // Ligne de stories de « Amis » (1) et « Suivis » (3) : 0 rangée · 1 une ligne · 2 grande
  final List<ValueNotifier<int>> _storyMode = [
    ValueNotifier<int>(1),
    ValueNotifier<int>(1),
    ValueNotifier<int>(1),
    ValueNotifier<int>(1),
  ];
  double _storyPull = 0;
  final List<ValueNotifier<double>> _storyP = List.generate(
    4,
    (_) => ValueNotifier<double>(0.0),
  );
  final ValueNotifier<bool> _isFeedVisible = ValueNotifier<bool>(true);
  final SessionManager _sessionManager = SessionManager();
  final AuthService _authService = AuthService();
  Timer? _secondaryHomeLoadTimer;

  @override
  void initState() {
    super.initState();
    LiveRegistry.start();
    LiveRegistry.byUser.addListener(_onLivesChanged);
    _tabsControllerAuth = _sessionManager.isAuthenticated;
    _mobileTabsController = PageController(
      initialPage: _tabsControllerAuth ? 2 : 1,
    );
    _fetchVideos().whenComplete(() {
      if (!mounted) return;
      // Donne la priorité au premier chargement vidéo avant les appels annexes.
      _secondaryHomeLoadTimer = Timer(
        const Duration(milliseconds: 1200),
        _loadSecondaryHomeData,
      );
    });
    DeepLinkService.videoId.addListener(_onDeepLink);
    DeepLinkService.seriesId.addListener(_onSeriesDeepLink);
    DeepLinkService.start();
    _onDeepLink();
    _onSeriesDeepLink();
  }

  void _loadSecondaryHomeData() {
    if (!mounted) return;
    _loadPromos();
    _fetchUnreadNotificationsCount();
    if (_sessionManager.isAuthenticated) {
      _fetchStories();
      _fetchFollowedUsers();
      _fetchUnreadMessages();
    }
  }

  // « Pour toi » : le serveur classe les vidéos par pertinence et les envoie page par page.
  // Le seed change à chaque actualisation (nouveau mélange) mais reste le même
  // pendant le défilement, pour qu'une vidéo n'apparaisse jamais deux fois.
  static const int _forYouPageSize = 10;
  String _forYouSeed = '';
  int _forYouPage = 1;
  int _forYouLastPage = 1;
  bool _isLoadingMore = false;

  Map<String, String> get _forYouHeaders => {
    'Accept': 'application/json',
    if (_sessionManager.isAuthenticated)
      'Authorization': 'Bearer ${_sessionManager.authToken}',
  };

  // Lien partagé : on ouvre REEM directement sur cette vidéo, puis on peut défiler vers les suivantes
  void _onDeepLink() {
    final id = DeepLinkService.videoId.value;
    if (id == null) return;
    DeepLinkService.videoId.value = null; // pris en compte une seule fois
    _loadSharedVideo(id);
  }

  void _onSeriesDeepLink() {
    final id = DeepLinkService.seriesId.value;
    if (id == null) return;
    DeepLinkService.seriesId.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _openSharedSeries(id));
  }

  Future<void> _openSharedSeries(int id) async {
    try {
      final response = await http.get(
        Uri.parse('${AuthService.baseUrl}/series/$id'),
        headers: _forYouHeaders,
      ).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200 || !mounted) return;
      final data = jsonDecode(response.body) as Map;
      final rawEpisodes = data['episodes'];
      final episodes = [for (final item in (rawEpisodes is List ? rawEpisodes : const []))
        if (item is Map) Map<String, dynamic>.from(item)];
      if (episodes.isEmpty || !mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => EpisodePlayerScreen(
        title: '${data['title'] ?? 'Mini-drama'}',
        episodes: episodes,
        seriesId: id,
        price: int.tryParse('${data['price_coins'] ?? 0}') ?? 0,
        authorPhoto: data['user'] is Map ? (data['user'] as Map)['profile_photo_path']?.toString() : null,
        authorName: data['user'] is Map ? (data['user'] as Map)['name']?.toString() : null,
      )));
    } catch (_) {}
  }

  Future<void> _loadSharedVideo(int id) async {
    try {
      final r = await http
          .get(
            Uri.parse('${AuthService.baseUrl}/videos/$id'),
            headers: _forYouHeaders,
          )
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return;
      final data = jsonDecode(r.body);
      final video = data is Map && data['data'] is Map ? data['data'] : data;
      if (video is Map && mounted) {
        setState(() => _sharedVideo = Map<String, dynamic>.from(video));
        if (_visibleMobileTabIds.contains(2))
          _activateMobileFeedTab(2, animate: false);
        _resetFeedPosition(2);
      }
    } catch (_) {}
  }

  List<dynamic> _withShared(List<dynamic> base) {
    final shared = _sharedVideo;
    if (shared == null) return base;
    return [
      shared,
      ...base.where((v) => !(v is Map && '${v['id']}' == '${shared['id']}')),
    ];
  }

  Future<void> _loadPromos() async {
    final list = await FeedPromoService.fetch();
    if (mounted && list.isNotEmpty) setState(() => _promos = list);
  }

  /// Glisse une publication (article / mini drama) toutes les 5 vidéos, sans toucher aux listes d'origine
  List<dynamic> _withPromos(List<dynamic> base) {
    if (_promos.isEmpty || base.length < 4) return base;
    final out = <dynamic>[];
    var p = 0;
    for (var i = 0; i < base.length; i++) {
      out.add(base[i]);
      if ((i + 1) % 5 == 0) {
        out.add(_promos[p % _promos.length]);
        p++;
      }
    }
    return out;
  }

  Timer? _forYouRetry;
  int _forYouFails = 0;

  Future<void> _fetchVideos() async {
    if (!mounted) return;
    _forYouRetry?.cancel();
    if (_videos.isEmpty && !_isLoading) setState(() => _isLoading = true);
    _forYouSeed = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    _forYouPage = 1;
    try {
      final response = await http
          .get(
            Uri.parse(
              "${AuthService.baseUrl}/videos/for-you?page=1&per_page=$_forYouPageSize&seed=$_forYouSeed",
            ),
            headers: _forYouHeaders,
          )
          .timeout(const Duration(seconds: 60));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (!mounted) return;
        _forYouFails = 0;
        setState(() {
          _videos = List<dynamic>.from(data['data'] ?? []);
          _forYouLastPage = (data['last_page'] as num?)?.toInt() ?? 1;
          _isLoading = false;
        });
        _resetFeedPosition(2);
      } else {
        _scheduleForYouRetry();
      }
    } catch (e) {
      debugPrint("Erreur lors de la récupération des vidéos : $e");
      _scheduleForYouRetry();
    }
  }

  // Pas de réseau ou serveur en train de se réveiller : on garde le chargement à l'écran
  // (jamais « Aucune vidéo disponible » à tort) et on réessaie tout seul.
  void _scheduleForYouRetry() {
    if (!mounted) return;
    if (_videos.isNotEmpty) {
      // Actualisation ratée alors que des vidéos sont déjà affichées : on les garde.
      if (_isLoading) setState(() => _isLoading = false);
      return;
    }
    if (!_isLoading) setState(() => _isLoading = true);
    _forYouFails++;
    final seconds = (2 + _forYouFails * 2).clamp(3, 10);
    _forYouRetry?.cancel();
    _forYouRetry = Timer(Duration(seconds: seconds), _fetchVideos);
  }

  // Charge la page suivante quand on approche de la fin (défilement infini)
  Future<void> _loadMoreVideos() async {
    if (_isLoadingMore || _isLoading || _forYouPage >= _forYouLastPage) return;
    _isLoadingMore = true;
    final next = _forYouPage + 1;
    try {
      final response = await http.get(
        Uri.parse(
          "${AuthService.baseUrl}/videos/for-you?page=$next&per_page=$_forYouPageSize&seed=$_forYouSeed",
        ),
        headers: _forYouHeaders,
      );
      if (response.statusCode == 200 && mounted) {
        final data = jsonDecode(response.body);
        final known = _videos.map((v) => (v as Map)['id']).toSet();
        final fresh = List<dynamic>.from(
          data['data'] ?? [],
        ).where((v) => !known.contains((v as Map)['id'])).toList();
        setState(() {
          _videos = [..._videos, ...fresh];
          _forYouPage = next;
          _forYouLastPage =
              (data['last_page'] as num?)?.toInt() ?? _forYouLastPage;
        });
      }
    } catch (e) {
      debugPrint('Erreur chargement de la suite du fil : $e');
    } finally {
      _isLoadingMore = false;
    }
  }

  // Après une actualisation : on revient à la première vidéo et elle se lance toute seule
  void _resetFeedPosition(int tab) {
    _mobileVideoIndices[tab] = 0;
    final isActive =
        (tab == 2 && _currentBottomIndex == 0 && _mobileFeedTabIndex == 2) ||
        (tab == 3 && _currentBottomIndex == 0 && _mobileFeedTabIndex == 3) ||
        (tab == 1 && _currentBottomIndex == 1);
    if (!isActive) return;
    _currentIndex = 0;
    _loopCycles.clear();
    _loopLens.clear();
    _visibleVideoIndex.value = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_feedPageController.hasClients) _feedPageController.jumpToPage(0);
    });
  }

  Future<void> _fetchUserVideos() async {
    if (!_sessionManager.isAuthenticated) return;

    setState(() => _isLoadingUserVideos = true);
    final String apiUrl = "${AuthService.baseUrl}/user/videos";

    try {
      final response = await http.get(
        Uri.parse(apiUrl),
        headers: {'Authorization': 'Bearer ${_sessionManager.authToken}'},
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        setState(() {
          _userVideos = data;
        });
      }
    } catch (e) {
      print("Erreur vidéos utilisateur : $e");
    } finally {
      setState(() => _isLoadingUserVideos = false);
    }
  }

  // Amis / Suivis : tant que la réponse n'est pas arrivée, on affiche le chargement (pas « Rien à voir »).
  bool _friendsLoading = true;
  bool _followingLoading = true;
  Timer? _friendsRetry;
  Timer? _followingRetry;
  int _friendsFails = 0;
  int _followingFails = 0;

  Future<void> _fetchFriendsVideos() async {
    _friendsRetry?.cancel();
    if (!_sessionManager.isAuthenticated) {
      setState(() {
        _friendsVideos = [];
        _friendsLoading = false;
      });
      return;
    }
    if (_friendsVideos.isEmpty && !_friendsLoading) setState(() => _friendsLoading = true);

    try {
      final response = await http
          .get(
            Uri.parse('${AuthService.baseUrl}/videos/friends'),
            headers: {'Authorization': 'Bearer ${_sessionManager.authToken}'},
          )
          .timeout(const Duration(seconds: 60));
      if (!mounted) return;
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final videos = List<dynamic>.from(data['data'] ?? []);
        _friendsFails = 0;
        setState(() {
          _friendsVideos = videos;
          _friendsLoading = false;
        });
        _resetFeedPosition(1);
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        setState(() => _friendsLoading = false);
      } else {
        _retryFriends();
      }
    } catch (e) {
      debugPrint('Erreur amis vidéos : $e');
      _retryFriends();
    }
  }

  void _retryFriends() {
    if (!mounted) return;
    if (_friendsVideos.isNotEmpty) {
      if (_friendsLoading) setState(() => _friendsLoading = false);
      return;
    }
    _friendsFails++;
    _friendsRetry?.cancel();
    _friendsRetry = Timer(Duration(seconds: (2 + _friendsFails * 2).clamp(3, 10)), _fetchFriendsVideos);
  }

  Future<void> _fetchFollowingVideos() async {
    _followingRetry?.cancel();
    if (!_sessionManager.isAuthenticated) {
      setState(() {
        _followingVideos = [];
        _followingLoading = false;
      });
      return;
    }
    if (_followingVideos.isEmpty && !_followingLoading) setState(() => _followingLoading = true);

    try {
      final response = await http
          .get(
            Uri.parse('${AuthService.baseUrl}/videos/following'),
            headers: {'Authorization': 'Bearer ${_sessionManager.authToken}'},
          )
          .timeout(const Duration(seconds: 60));
      if (!mounted) return;
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final videos = List<dynamic>.from(data['data'] ?? []);
        _followingFails = 0;
        setState(() {
          _followingVideos = videos;
          _followingLoading = false;
        });
        _resetFeedPosition(3);
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        setState(() => _followingLoading = false);
      } else {
        _retryFollowing();
      }
    } catch (e) {
      debugPrint('Erreur vidéos suivies : $e');
      _retryFollowing();
    }
  }

  void _retryFollowing() {
    if (!mounted) return;
    if (_followingVideos.isNotEmpty) {
      if (_followingLoading) setState(() => _followingLoading = false);
      return;
    }
    _followingFails++;
    _followingRetry?.cancel();
    _followingRetry = Timer(Duration(seconds: (2 + _followingFails * 2).clamp(3, 10)), _fetchFollowingVideos);
  }

  void _onLivesChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _fetchUnreadMessages() async {
    if (!_sessionManager.isAuthenticated) return;
    try {
      final list = await InboxService().fetchConversations();
      var n = 0;
      for (final c in list) {
        if (c is Map) n += int.tryParse('${c['unread_count'] ?? 0}') ?? 0;
      }
      if (mounted) setState(() => _unreadMessagesCount = n);
    } catch (_) {}
  }

  Future<void> _fetchFollowedUsers() async {
    if (!_sessionManager.isAuthenticated) return;
    try {
      final response = await http.get(
        Uri.parse('${AuthService.baseUrl}/users/following'),
        headers: {
          'Authorization': 'Bearer ${_sessionManager.authToken}',
          'Accept': 'application/json',
        },
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = data is List
            ? data
            : (data is Map ? (data['data'] ?? []) : []);
        if (mounted) {
          setState(
            () => _followedUsers = [
              for (final u in list)
                if (u is Map) Map<String, dynamic>.from(u),
            ],
          );
        }
      }
    } catch (e) {
      debugPrint('Comptes suivis : $e');
    }
  }

  Future<void> _fetchStories() async {
    PushService.init();
    StoryRegistry.refresh();
    final groups = await StoryService().fetchStories();
    if (mounted) setState(() => _storyGroups = groups);
  }

  Future<void> _refreshStoriesQuiet() async {
    if (!_sessionManager.isAuthenticated) return;
    final groups = await StoryService().fetchStories();
    if (mounted) setState(() => _storyGroups = groups);
  }

  void _openStoryGroup(StoryGroup g) {
    final i = _storyGroups.indexOf(g);
    if (i >= 0) _openStoryViewer(i);
  }

  /// Tirer vers le bas au début du fil : la ligne de stories s'agrandit.
  /// Pousser vers le haut : elle se range (Suivis) ou devient deux mini-cercles (Amis).
  bool _onStoryScroll(int tab, ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final mode = _storyMode[tab];
    if (n is OverscrollNotification) {
      if (n.overscroll < 0) {
        _storyPull += -n.overscroll;
        if (_storyPull > 30 && mode.value != 2) {
          mode.value = 2;
          _refreshStoriesQuiet();
        }
      }
    } else if (n is ScrollUpdateNotification) {
      final px = n.metrics.pixels;
      if (px < -30) {
        if (mode.value != 2) mode.value = 2;
      } else if (px > 20 && mode.value != 0) {
        mode.value = 0;
      }
    } else if (n is ScrollEndNotification) {
      _storyPull = 0;
      if (n.metrics.pixels <= 1 && mode.value == 0) mode.value = 1;
    }
    return false;
  }

  Future<void> _openLiveCamera() async {
    if (!_sessionManager.isAuthenticated) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AuthScreen()),
      );
      return;
    }
    _isFeedVisible.value = false;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const UploadScreen(startOnLive: true)),
    );
    if (mounted) _isFeedVisible.value = true;
  }

  Future<void> _openStoryViewer(int index) async {
    _isFeedVisible.value = false;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            StoryViewerScreen(groups: _storyGroups, startGroup: index),
      ),
    );
    if (!mounted) return;
    _isFeedVisible.value = true;
    _fetchStories();
  }

  Future<void> _addStory() async {
    final posted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const UploadScreen(storyMode: true)),
    );
    if (posted == true) _fetchStories();
  }

  Future<void> _fetchExploreVideos() async {
    if (!mounted) return;
    if (_exploreVideos.isEmpty && !_isLoadingExplore) {
      setState(() => _isLoadingExplore = true);
    }
    final String apiUrl =
        "${AuthService.baseUrl}/videos?per_page=40&order=recent";

    try {
      final response = await http.get(
        Uri.parse(apiUrl),
        headers: _sessionManager.isAuthenticated
            ? {'Authorization': 'Bearer ${_sessionManager.authToken}'}
            : null,
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        setState(() {
          _exploreVideos = data['data'] ?? [];
        });
      }
    } catch (e) {
      print("Erreur exploration vidéos : $e");
    } finally {
      setState(() => _isLoadingExplore = false);
    }
  }

  Future<void> _fetchUnreadNotificationsCount() async {
    if (!_sessionManager.isAuthenticated) {
      setState(() => _unreadNotificationsCount = 0);
      return;
    }

    try {
      final response = await http.get(
        Uri.parse('${AuthService.baseUrl}/notifications'),
        headers: {
          'Authorization': 'Bearer ${_sessionManager.authToken}',
          'Accept': 'application/json',
        },
      );
      if (response.statusCode == 200) {
        final List<dynamic> notifications = jsonDecode(response.body);
        final int count = notifications.where((notification) {
          return notification['read_at'] == null;
        }).length;
        setState(() => _unreadNotificationsCount = count);
      }
    } catch (e) {
      print('Erreur récupération notifications non lues : $e');
    }
  }

  void _updateUnreadNotificationsCount(int count) {
    setState(() => _unreadNotificationsCount = count);
  }

  void _selectDesktopSection(int section) {
    setState(() {
      _desktopSection = section;
      _isDesktopMenuOpen = false;
      _desktopPanel = null;
      _currentBottomIndex = switch (section) {
        0 || 1 => 0,
        2 || 3 => 1,
        4 || 5 => 3,
        _ => 4,
      };
      _isFeedVisible.value = section <= 3;
      for (final visibility in _mobileTabVisibility) {
        visibility.value = false;
      }
      _currentIndex = 0;
      _visibleVideoIndex.value = 0;
    });
    if (_feedPageController.hasClients) _feedPageController.jumpToPage(0);

    switch (section) {
      case 0:
        if (_videos.isEmpty) _fetchVideos();
        break;
      case 1:
        if (_exploreVideos.isEmpty) _fetchExploreVideos();
        if (_sessionManager.isAuthenticated) _fetchStories();
        break;
      case 2:
        if (_followingVideos.isEmpty) _fetchFollowingVideos();
        break;
      case 3:
        if (_friendsVideos.isEmpty) _fetchFriendsVideos();
        break;
      case 4:
      case 5:
        _fetchUnreadNotificationsCount();
        break;
      case 6:
        if (_sessionManager.isAuthenticated) {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const UploadScreen()),
          ).then((_) => _fetchVideos());
        } else {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AuthScreen()),
          );
        }
        break;
      case 7:
        // ProfileScreen charge ses propres publications au besoin.
        break;
    }
  }

  void _activateMobileFeedTab(
    int index, {
    bool animate = false,
    bool refresh = false,
  }) {
    final visibleTabs = _visibleMobileTabIds;
    final pageIndex = visibleTabs.indexOf(index);
    if (pageIndex < 0) return;
    if (animate &&
        _mobileTabsController.hasClients &&
        _mobileTabsController.page?.round() != pageIndex) {
      // Saut direct : une animation activerait aussi les onglets traversés.
      _mobileTabsController.jumpToPage(pageIndex);
    }
    setState(() {
      _mobileFeedTabIndex = index;
      _currentBottomIndex = index == 1 ? 1 : 0;
      _visibleVideoIndex.value = _mobileVideoIndices[index];
      for (var tab = 0; tab < _mobileTabVisibility.length; tab++) {
        _mobileTabVisibility[tab].value = tab == index;
      }
    });
    if (index == 1 || index == 3) _storyMode[index].value = 1;
    if (index == 0 && (refresh || _exploreVideos.isEmpty)) _fetchExploreVideos();
    if (index == 0 && _sessionManager.isAuthenticated) _fetchStories();
    if (index == 1 && (refresh || _friendsVideos.isEmpty)) _fetchFriendsVideos();
    if (index == 1 && refresh) _fetchStories();
    if (index == 2 && (refresh || _videos.isEmpty)) _fetchVideos();
    if (index == 3 && (refresh || _followingVideos.isEmpty)) _fetchFollowingVideos();
    if (index == 3 && refresh) _fetchStories();
  }

  // Accueil : Communauté | Pour toi.  Amis : un écran à part (titre « Amis » seulement)
  List<int> get _visibleMobileTabIds => _currentBottomIndex == 1
      ? const [1]
      : (_sessionManager.isAuthenticated ? const [0, 3, 2] : const [0, 2]);

  Future<void> _openLoginScreen() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
    if (!mounted) return;
    if (!_sessionManager.isAuthenticated) return;
    setState(() {
      _mobileFeedTabIndex = 2;
    });
    _fetchVideos();
    _fetchFollowingVideos();
    _fetchUnreadNotificationsCount();
    _fetchStories();
    _fetchFollowedUsers();
  }

  void _showDesktopSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SettingsScreen(onLogout: _logout)),
    );
  }

  void _showDesktopInfo(String title) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(
          _isEnglish
              ? 'This section is not available yet.'
              : 'Cette rubrique sera bientôt disponible.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_isEnglish ? 'Close' : 'Fermer'),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopSidebar() {
    final collapsed = _isSidebarCollapsed || _desktopPanel != null;
    final sidebarColor = context.reem.sidebar;
    final textColor = context.reem.text;
    final navItems = <(IconData, String, int)>[
      (Icons.home_filled, _isEnglish ? 'For you' : 'Pour toi', 0),
      (Icons.explore_outlined, _isEnglish ? 'Explore' : 'Explorer', 1),
      if (_sessionManager.isAuthenticated)
        (
          Icons.person_add_alt_1_outlined,
          _isEnglish ? 'Following' : 'Suivis',
          2,
        ),
      (Icons.group_outlined, _isEnglish ? 'Friends' : 'Amis', 3),
      (Icons.movie_filter_outlined, 'Mini-dramas', 8),
      (Icons.sensors_rounded, 'LIVE', 9),
      (Icons.forum_outlined, _isEnglish ? 'Messages' : 'Messages', 4),
      (Icons.notifications_none, _isEnglish ? 'Activity' : 'Activité', 5),
      (Icons.video_call_outlined, _isEnglish ? 'Upload' : 'Importer', 6),
      (Icons.person_outline, _isEnglish ? 'Profile' : 'Profil', 7),
    ];

    return Container(
      width: collapsed ? 76 : 248,
      margin: const EdgeInsets.fromLTRB(10, 10, 6, 10),
      decoration: BoxDecoration(
        color: sidebarColor,
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [BoxShadow(color: ReemColors.primary, offset: Offset(0, 4))],
      ),
      padding: const EdgeInsets.fromLTRB(10, 18, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              collapsed ? 0 : 14,
              6,
              collapsed ? 0 : 8,
              24,
            ),
            child: collapsed
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Image.asset('assets/images/reem_logo.png', width: 30, height: 30),
                      IconButton(
                        tooltip: 'Développer le menu',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 26,
                          height: 32,
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() {
                          _isSidebarCollapsed = false;
                          _desktopPanel = null;
                        }),
                        icon: Icon(
                          Icons.chevron_right,
                          color: textColor,
                          size: 20,
                        ),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Image.asset('assets/images/reem_logo.png', width: 34, height: 34),
                      const SizedBox(width: 10),
                      Text(
                        'REEM',
                        style: TextStyle(
                          color: textColor,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Réduire le menu',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() {
                          _isSidebarCollapsed = true;
                          _desktopPanel = null;
                        }),
                        icon: Icon(Icons.chevron_left, color: textColor),
                      ),
                    ],
                  ),
          ),
          if (collapsed)
            IconButton(
              tooltip: _isEnglish ? 'Search' : 'Rechercher',
              onPressed: _searchVideos,
              icon: Icon(Icons.search, color: textColor),
            )
          else
            OutlinedButton.icon(
              onPressed: _searchVideos,
              icon: const Icon(Icons.search),
              label: Text(_isEnglish ? 'Search' : 'Rechercher'),
              style: OutlinedButton.styleFrom(
                foregroundColor: textColor,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
              ),
            ),
          const SizedBox(height: 18),
          Expanded(
            child: ListView.builder(
              itemCount:
                  navItems.length + (_sessionManager.isAuthenticated ? 1 : 0),
              itemBuilder: (context, index) {
                if (index >= navItems.length)
                  return _buildFollowedSection(collapsed);
                final item = navItems[index];
                final selected = item.$3 == 9
                    ? _desktopPanel == 'live'
                    : item.$3 == 4
                    ? _desktopPanel == 'messages'
                    : item.$3 == 5
                    ? _desktopPanel == 'activity'
                    : _desktopSection == item.$3 && _desktopPanel == null;
                final badge = item.$3 == 4
                    ? _unreadMessagesCount
                    : item.$3 == 5
                    ? _unreadNotificationsCount
                    : 0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(type: MaterialType.transparency, child: ListTile(
                    dense: true,
                    shape: const StadiumBorder(),
                    selected: selected,
                    selectedTileColor: context.isDarkMode
                        ? const Color(0xFF2B1D50)
                        : const Color(0xFFE6D8FC),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: collapsed ? 0 : 12,
                    ),
                    minLeadingWidth: collapsed ? 0 : 40,
                    horizontalTitleGap: collapsed ? 0 : 8,
                    leadingAndTrailingTextStyle: TextStyle(color: textColor),
                    leading: Tooltip(
                      message: item.$2,
                      child: item.$3 == 6
                          ? Container(
                              width: 34,
                              height: 34,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(
                                  begin: Alignment.bottomLeft,
                                  end: Alignment.topRight,
                                  colors: [Color(0xFF2E0A9E), Color(0xFF9B10E0), ReemColors.accent],
                                ),
                              ),
                              child: const Icon(Icons.videocam_rounded, color: Colors.white, size: 19),
                            )
                          : Icon(
                        item.$1,
                        color: selected
                            ? (context.isDarkMode ? Colors.white : ReemColors.primary)
                            : context.reem.textMuted,
                      ),
                    ),
                    title: collapsed
                        ? null
                        : Text(
                            item.$2,
                            style: TextStyle(
                              color: textColor,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                    trailing: !collapsed && badge > 0
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: ReemColors.like,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              badge > 99 ? '99+' : '$badge',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          )
                        : null,
                    onTap: () {
                      if (item.$3 == 8) {
                        setState(() => _desktopPanel = null);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const MiniDramasScreen(),
                          ),
                        );
                      } else if (item.$3 == 9) {
                        setState(
                          () => _desktopPanel = _desktopPanel == 'live'
                              ? null
                              : 'live',
                        );
                      } else if (item.$3 == 4 || item.$3 == 5) {
                        final key = item.$3 == 4 ? 'messages' : 'activity';
                        setState(
                          () =>
                              _desktopPanel = _desktopPanel == key ? null : key,
                        );
                        if (_desktopPanel == null && item.$3 == 4)
                          _fetchUnreadMessages();
                      } else {
                        _selectDesktopSection(item.$3);
                      }
                    },
                  )),
                );
              },
            ),
          ),
          ListTile(
            dense: true,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            selected: _desktopPanel == 'more' || _desktopPanel == 'settings',
            selectedTileColor: textColor.withValues(alpha: 0.08),
            leading: Icon(Icons.more_horiz_rounded, color: textColor),
            title: collapsed
                ? null
                : Text(
                    _isEnglish ? 'More' : 'Plus',
                    style: TextStyle(color: textColor),
                  ),
            contentPadding: EdgeInsets.symmetric(
              horizontal: collapsed ? 0 : 12,
            ),
            minLeadingWidth: collapsed ? 0 : 40,
            horizontalTitleGap: collapsed ? 0 : 8,
            onTap: () => setState(
              () => _desktopPanel =
                  (_desktopPanel == 'more' || _desktopPanel == 'settings')
                  ? null
                  : 'more',
            ),
          ),
        ],
      ),
    );
  }

  // ── Comptes suivis (menu de gauche) ──
  Widget _followedAvatar(Map<String, dynamic> u, double radius) {
    final photo = absoluteMediaUrl(u['profile_photo_path']?.toString());
    final name = (u['name'] ?? '?').toString();
    return CircleAvatar(
      radius: radius,
      backgroundColor: context.reem.surfaceHigh,
      backgroundImage: photo != null ? NetworkImage(photo) : null,
      child: photo != null
          ? null
          : Text(
              name.isEmpty ? '?' : name[0].toUpperCase(),
              style: TextStyle(
                color: context.reem.text,
                fontWeight: FontWeight.w800,
                fontSize: radius * 0.8,
              ),
            ),
    );
  }

  void _openFollowedProfile(Map<String, dynamic> u) {
    final id = int.tryParse('${u['id']}');
    if (id == null) return;
    final live = LiveRegistry.of(id);
    if (live != null) {
      openLive(context, live);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProfileScreen(userId: id)),
    );
  }

  Widget _buildFollowedSection(bool collapsed) {
    final text = context.reem.text;
    if (collapsed) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Tooltip(
          message: _isEnglish ? 'Followed accounts' : 'Comptes suivis',
          child: ListTile(
            dense: true,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            selected: _desktopPanel == 'following',
            selectedTileColor: text.withValues(alpha: 0.08),
            contentPadding: EdgeInsets.zero,
            minLeadingWidth: 0,
            horizontalTitleGap: 0,
            leading: Icon(Icons.people_alt_outlined, color: text),
            onTap: () => setState(
              () => _desktopPanel = _desktopPanel == 'following'
                  ? null
                  : 'following',
            ),
          ),
        ),
      );
    }
    if (_followedUsers.isEmpty) return const SizedBox.shrink();
    final shown = _followedUsers.take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        Divider(height: 1, color: context.reem.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
          child: Text(
            _isEnglish ? 'Followed accounts' : 'Comptes suivis',
            style: TextStyle(
              color: context.reem.textMuted,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        for (final u in shown)
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openFollowedProfile(u),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(
                children: [
                  _followedAvatar(u, 16),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${u['name'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: text,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  if (LiveRegistry.of(int.tryParse('${u['id']}')) != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: ReemColors.like,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: const Text(
                        'LIVE',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (_followedUsers.length > 5)
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _desktopPanel = 'following'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Text(
                    _isEnglish ? 'See all' : 'Voir tout',
                    style: const TextStyle(
                      color: ReemColors.primary,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.expand_more_rounded,
                    color: ReemColors.primary,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // ── Fenêtre latérale (comme TikTok web) : s'ouvre à droite du menu réduit ──
  Widget _buildDesktopPanel() {
    final panel = _desktopPanel!;
    final text = context.reem.text;
    final isSoon = panel.startsWith('soon:');
    final title = panel == 'following'
        ? (_isEnglish ? 'Followed accounts' : 'Comptes suivis')
        : panel == 'live'
        ? 'LIVE'
        : panel == 'settings'
        ? (_isEnglish ? 'General settings' : 'Réglages généraux')
        : isSoon
        ? panel.substring(5)
        : (_isEnglish ? 'More' : 'Plus');
    void close() => setState(() => _desktopPanel = null);

    if (panel == 'messages' || panel == 'activity') {
      final isMsg = panel == 'messages';
      return TweenAnimationBuilder<double>(
        key: ValueKey(panel),
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Transform.translate(
          offset: Offset(-36 * (1 - t), 0),
          child: Opacity(opacity: t, child: child),
        ),
        child: Material(
          color: context.reem.sidebar,
          elevation: 12,
          child: SizedBox(
            width: 390,
            child: MessagesScreen(
              mode: isMsg
                  ? MessagesMode.conversations
                  : MessagesMode.notifications,
              onClose: () {
                close();
                if (isMsg) _fetchUnreadMessages();
              },
              onExpand: isMsg
                  ? () {
                      close();
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (ctx) => Scaffold(
                            backgroundColor: context.reem.sidebar,
                            body: SafeArea(
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 760,
                                  ),
                                  child: MessagesScreen(
                                    mode: MessagesMode.conversations,
                                    onClose: () => Navigator.pop(ctx),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ).then((_) => _fetchUnreadMessages());
                    }
                  : null,
              onUnreadCountChanged: _updateUnreadNotificationsCount,
            ),
          ),
        ),
      );
    }

    Widget body;
    if (panel == 'live') {
      body = const LiveListView(columns: 2);
    } else if (panel == 'settings') {
      body = SettingsScreen(embedded: true, onLogout: _logout);
    } else if (isSoon) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: ReemColors.gradient,
                ),
                child: const Icon(
                  Icons.hourglass_top_rounded,
                  color: Colors.white,
                  size: 34,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                _isEnglish ? 'Coming soon' : 'Bientôt disponible',
                style: TextStyle(
                  color: text,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _isEnglish
                    ? 'We are working on it. Stay tuned!'
                    : 'On y travaille. Reste connecté !',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.reem.textMuted),
              ),
            ],
          ),
        ),
      );
    } else if (panel == 'following') {
      body = _followedUsers.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(
                  _isEnglish
                      ? 'You do not follow anyone yet.'
                      : 'Tu ne suis personne pour le moment.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.reem.textMuted),
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
              itemCount: _followedUsers.length,
              itemBuilder: (context, i) {
                final u = _followedUsers[i];
                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _openFollowedProfile(u),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: ReemColors.gradient,
                          ),
                          child: _followedAvatar(u, 22),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            '${u['name'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: text,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: context.reem.surfaceHigh,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            _isEnglish ? 'View' : 'Voir',
                            style: TextStyle(
                              color: text,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
    } else {
      Widget section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
        child: Text(
          t,
          style: TextStyle(
            color: context.reem.textMuted,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      void act(VoidCallback f) {
        setState(() => _desktopPanel = null);
        f();
      }

      final settings = AppSettings.instance;
      Widget themeChoice(ThemeMode m, IconData ic, String tip) {
        final on = settings.themeMode == m;
        return Tooltip(
          message: tip,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () {
              settings.update(() => settings.themeMode = m);
              setState(() {});
            },
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: on ? context.reem.sidebar : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                ic,
                size: 17,
                color: on ? ReemColors.primary : context.reem.textMuted,
              ),
            ),
          ),
        );
      }

      body = ListView(
        children: [
          section(_isEnglish ? 'Settings' : 'Paramètres'),
          _buildMoreItem(
            Icons.settings_outlined,
            _isEnglish ? 'General settings' : 'Réglages généraux',
            () => setState(() => _desktopPanel = 'settings'),
            text,
          ),
          ListTile(
            dense: true,
            leading: Icon(Icons.translate_rounded, size: 20, color: text),
            title: Text(
              _isEnglish ? 'English' : 'Français',
              style: TextStyle(color: text, fontSize: 13),
            ),
            trailing: Icon(
              Icons.swap_horiz_rounded,
              size: 18,
              color: context.reem.textMuted,
            ),
            onTap: () => setState(() => _isEnglish = !_isEnglish),
          ),
          ListTile(
            dense: true,
            leading: Icon(Icons.dark_mode_outlined, size: 20, color: text),
            title: Text(
              _isEnglish ? 'Dark mode' : 'Mode sombre',
              style: TextStyle(color: text, fontSize: 13),
            ),
            trailing: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: context.reem.surfaceHigh,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  themeChoice(
                    ThemeMode.system,
                    Icons.tune_rounded,
                    _isEnglish ? 'Device' : 'Appareil',
                  ),
                  themeChoice(
                    ThemeMode.dark,
                    Icons.dark_mode_outlined,
                    _isEnglish ? 'Dark' : 'Sombre',
                  ),
                  themeChoice(
                    ThemeMode.light,
                    Icons.light_mode_outlined,
                    _isEnglish ? 'Light' : 'Clair',
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 24),
          section(_isEnglish ? 'Tools' : 'Outils'),
          _buildMoreItem(
            Icons.video_library_outlined,
            'Reem Studio',
            () => act(
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const StudioScreen()),
              ),
            ),
            text,
          ),
          _buildMoreItem(
            Icons.auto_awesome_outlined,
            _isEnglish ? 'Create Reem effects' : 'Effets REEM',
            () => act(
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const EffectsScreen()),
              ),
            ),
            text,
          ),
          _buildMoreItem(
            Icons.trending_up_rounded,
            _isEnglish ? 'Promote a post' : 'Promouvoir la publication',
            () => act(
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PromoteScreen()),
              ),
            ),
            text,
          ),
          _buildMoreItem(
            Icons.live_tv_outlined,
            _isEnglish ? 'LIVE tools' : 'Outils LIVE',
            () => act(
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const LiveToolsScreen()),
              ),
            ),
            text,
          ),
          _buildMoreItem(
            Icons.movie_filter_outlined,
            'Mini-dramas',
            () => act(
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MiniDramasScreen()),
              ),
            ),
            text,
          ),
          _buildMoreItem(
            Icons.library_music_outlined,
            'REEM MUSIC',
            () => act(
              () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const ReemMusicScreen(toCamera: true),
                ),
              ),
            ),
            text,
          ),
          _buildMoreItem(
            Icons.toll_outlined,
            _isEnglish ? 'My coins' : 'Obtenir des pièces',
            () => act(
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CoinsScreen()),
              ),
            ),
            text,
          ),
          _buildMoreItem(
            Icons.storefront_outlined,
            _isEnglish ? 'Sell on Reem' : 'Vendre sur Reem',
            () => act(
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MarketScreen()),
              ),
            ),
            text,
          ),
          _buildMoreItem(
            Icons.help_outline,
            _isEnglish ? 'Help center' : 'Centre d’aide',
            () => act(
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const HelpScreen()),
              ),
            ),
            text,
          ),
          const Divider(height: 24),
          if (_sessionManager.isAuthenticated)
            _buildMoreItem(
              Icons.logout,
              _isEnglish ? 'Log out' : 'Déconnexion',
              () => act(_logout),
              text,
            )
          else
            _buildMoreItem(
              Icons.login,
              _isEnglish ? 'Log in' : 'Connexion',
              () => act(_openLoginScreen),
              text,
            ),
        ],
      );
    }

    return TweenAnimationBuilder<double>(
      key: ValueKey(panel),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Transform.translate(
        offset: Offset(-36 * (1 - t), 0),
        child: Opacity(opacity: t, child: child),
      ),
      child: Material(
        color: context.reem.sidebar,
        elevation: 12,
        child: SizedBox(
          width: panel == 'settings' ? 440 : (panel == 'live' ? 420 : 340),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 14, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          color: text,
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Material(
                      color: context.reem.surfaceHigh,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: close,
                        child: SizedBox(
                          width: 36,
                          height: 36,
                          child: Icon(
                            Icons.close_rounded,
                            color: text,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMoreItem(
    IconData icon,
    String label,
    VoidCallback onTap,
    Color textColor,
  ) {
    return ListTile(
      dense: true,
      leading: Icon(icon, size: 20, color: textColor),
      title: Text(label, style: TextStyle(color: textColor, fontSize: 13)),
      onTap: onTap,
    );
  }

  void _logout() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: Colors.grey[900],
          title: const Text(
            'Déconnexion',
            style: TextStyle(color: Colors.white),
          ),
          content: const Text(
            'Êtes-vous sûr de vouloir vous déconnecter ?',
            style: TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () async {
                PushService.unregister();
                await _sessionManager.logout();
                if (!mounted) return;
                Navigator.of(context).pop();
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(builder: (_) => const AuthScreen()),
                );
              },
              child: const Text(
                'Déconnexion',
                style: TextStyle(color: Colors.red),
              ),
            ),
          ],
        );
      },
    );
  }

  void _showPhotoOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library, color: Colors.white),
              title: const Text(
                'Choisir une nouvelle photo',
                style: TextStyle(color: Colors.white),
              ),
              // Appel à la fonction commentée désactivé
              onTap: null,
            ),
            if (_sessionManager.currentUser?['profile_photo_path'] != null)
              ListTile(
                leading: const Icon(Icons.delete, color: Colors.red),
                title: const Text(
                  'Supprimer la photo actuelle',
                  style: TextStyle(color: Colors.red),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _deletePhoto();
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _deletePhoto() async {
    setState(() => _isUpdatingPhoto = true);
    try {
      final response = await _authService.deleteProfilePhoto(
        _sessionManager.authToken!,
      );
      if (response != null && response.containsKey('user')) {
        _sessionManager.setUser(response['user']);
        setState(() {});
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Photo supprimée')));
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erreur: $e')));
    } finally {
      setState(() => _isUpdatingPhoto = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 1120;
    return Theme(
      data: Theme.of(context),
      child: Scaffold(
        backgroundColor: context.reem.background,
        // Sur les onglets vidéo, le clavier ne pousse rien : il se pose par-dessus (comme TikTok)
        resizeToAvoidBottomInset:
            !(_currentBottomIndex == 0 || _currentBottomIndex == 1),
        extendBodyBehindAppBar: false,
        extendBody: false,

        appBar: null,

        body: UploadStatusHost(
          onPublished: () {
            final videoId = UploadTasks.publishedVideoId.value;
            _fetchVideos();
            if (_sessionManager.isAuthenticated) _fetchStories();
            if (videoId != null && mounted) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => VideoViewerScreen(videoId: videoId),
                  ),
                );
                UploadTasks.publishedVideoId.value = null;
              });
            }
          },
          child: isDesktop
              ? Row(
                  children: [
                    _buildDesktopSidebar(),
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(child: _buildDesktopContent()),
                          if (_desktopPanel != null)
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () =>
                                    setState(() => _desktopPanel = null),
                                child: ColoredBox(
                                  color: Colors.black.withValues(alpha: 0.28),
                                ),
                              ),
                            ),
                          if (_desktopPanel != null)
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              child: _buildDesktopPanel(),
                            ),
                        ],
                      ),
                    ),
                  ],
                )
              : Stack(
                  children: [
                    // La barre flotte sur le contenu : aucun fond derrière les boutons.
                    Positioned.fill(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: ReemNavController.hidden,
                        builder: (context, navHidden, child) {
                          final media = MediaQuery.of(context);
                          final inset = navHidden ? 0.0 : kReemNavHeight + media.padding.bottom;
                          return MediaQuery(
                            data: media.copyWith(padding: media.padding.copyWith(bottom: inset)),
                            child: child!,
                          );
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Offstage(
                              offstage: _currentBottomIndex > 1,
                              child: TickerMode(
                                enabled: _currentBottomIndex <= 1,
                                child: _buildMobileFeedScreen(),
                              ),
                            ),
                            Offstage(
                              offstage: _currentBottomIndex != 3,
                              child: _hasOpenedMessages
                                  ? TickerMode(
                                      enabled: _currentBottomIndex == 3,
                                      child: SafeArea(
                                        bottom: false,
                                        child: MessagesScreen(
                                          refreshSignal: _messagesRefreshSignal,
                                          onUnreadCountChanged:
                                              _updateUnreadNotificationsCount,
                                          bottomInset: kReemNavHeight,
                                        ),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            Offstage(
                              offstage: _currentBottomIndex != 4,
                              child: _hasOpenedProfile
                                  ? TickerMode(
                                      enabled: _currentBottomIndex == 4,
                                      child: SafeArea(
                                        bottom: false,
                                        child: _buildProfileScreen(),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ReemNavBar(
                      currentIndex: _currentBottomIndex,
                      messagesBadge: _unreadNotificationsCount,
                      onTap: (i) => i == 1 ? _openDiscover() : _handleBottomTap(i),
                    )),
                  ],
                ),
        ),
      ),
    );
  }

  void _handleBottomTap(int index) {
    ReemNavController.hidden.value = false;
    if (index == 2) {
      // Vérifier si l'utilisateur est connecté avant de publier
      if (_sessionManager.isAuthenticated) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const UploadScreen()),
        ).then((_) => _fetchVideos());
      } else {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const AuthScreen()),
        );
      }
    } else {
      if (index == 0 || index == 1) {
        // Accueil revient toujours au fil récent « Pour toi » ; Amis recharge
        // directement les dernières vidéos des amis.
        final tab = index == 1 ? 1 : 2;
        // On change d'abord l'écran actif : les onglets visibles en dépendent
        setState(() => _currentBottomIndex = index);
        _isFeedVisible.value = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final pageIndex = _visibleMobileTabIds.indexOf(tab);
          if (_mobileTabsController.hasClients && pageIndex >= 0) {
            _mobileTabsController.jumpToPage(pageIndex);
          }
          _activateMobileFeedTab(tab, refresh: true);
        });
      } else {
        _isFeedVisible.value = false;
        for (final visibility in _mobileTabVisibility) {
          visibility.value = false;
        }
      }

      if (index == 3 && _currentBottomIndex == 3) {
        _messagesRefreshSignal.value++;
      }
      if (index == 4 && _currentBottomIndex == 4) {
        setState(() => _profileReloadVersion++);
      }

      setState(() {
        _currentBottomIndex = index;
        if (index == 3) _hasOpenedMessages = true;
        if (index == 4) _hasOpenedProfile = true;
        if (index == 3) {
          _fetchUnreadNotificationsCount();
        }
      });
    }
  }

  Widget _buildMobileFeedScreen() {
    if (_tabsControllerAuth != _sessionManager.isAuthenticated) {
      _tabsControllerAuth = _sessionManager.isAuthenticated;
      final old = _mobileTabsController;
      _mobileTabsController = PageController(
        initialPage: _tabsControllerAuth ? 2 : 1,
      );
      _mobileFeedTabIndex = 2;
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    final visibleTabs = _visibleMobileTabIds;
    final tabLabels = {0: 'Communauté', 1: 'Amis', 3: 'Suivis', 2: 'Pour toi'};
    final safeTop = MediaQuery.paddingOf(context).top;
    final onGrid = _currentBottomIndex == 0 && _mobileFeedTabIndex == 0;
    final rc = context.reem;
    // Sur une vidéo : texte blanc ombré, sans fond. Sur la grille : couleurs du thème.
    final headColor = onGrid ? rc.text : Colors.white;
    final headShadows = onGrid
        ? const <Shadow>[]
        : const [Shadow(color: Colors.black54, blurRadius: 6)];

    Widget tabItem(String label, bool selected, VoidCallback onTap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 42,
          margin: const EdgeInsets.symmetric(horizontal: 11),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 3,
                color: selected ? (onGrid ? ReemColors.primary : Colors.white) : Colors.transparent,
              ),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? headColor : headColor.withValues(alpha: 0.7),
              shadows: headShadows,
              fontSize: 15,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ),
      );
    }

    // En-tête de la maquette : logo, actions, puis onglets. Sans fond.
    return Stack(
      children: [
        // Fond de page de la grille (les vidéos, elles, passent sous l'en-tête).
        // Toujours présent : sinon Flutter recrée le PageView à chaque changement d'onglet.
        Positioned.fill(child: ColoredBox(color: onGrid ? rc.background : Colors.black)),
        Positioned.fill(
          // La vidéo occupe tout l'écran ; la grille Communauté réserve déjà une partie de la marge.
          top: onGrid ? 46 : 0,
          child: PageView.builder(
            key: ValueKey(
              'tabs_${_currentBottomIndex == 1 ? 'amis' : 'accueil'}_${_sessionManager.isAuthenticated}',
            ),
            controller: _mobileTabsController,
            // Sur une vidéo, glisser à gauche ouvre le profil : on change d'onglet en touchant son nom
            // (ou en glissant à droite). Sur la Communauté (grille), le balayage reste libre.
            physics: _mobileFeedTabIndex == 0
                ? null
                : const NeverScrollableScrollPhysics(),
            itemCount: visibleTabs.length,
            onPageChanged: (page) => _activateMobileFeedTab(visibleTabs[page]),
            itemBuilder: (context, page) =>
                _buildMobileVideoPage(visibleTabs[page]),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Container(
            height: safeTop + 92,
            padding: EdgeInsets.only(top: safeTop),
            child: IconTheme(
              data: IconThemeData(color: headColor, shadows: headShadows),
              child: Column(
              children: [
                SizedBox(
                  height: 50,
                  child: Row(
                    children: [
                      const SizedBox(width: 14),
                      Image.asset('assets/images/reem_logo.png', width: 30, height: 30),
                      const SizedBox(width: 6),
                      Text(
                        'Reem',
                        style: TextStyle(color: headColor, shadows: headShadows, fontSize: 22, fontWeight: FontWeight.w900),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Rechercher une vidéo',
                        color: headColor,
                        onPressed: _searchVideos,
                        icon: const Icon(Icons.search_rounded),
                      ),
                      IconButton(
                        tooltip: 'Notifications',
                        color: headColor,
                        onPressed: () => _handleBottomTap(3),
                        icon: Badge(
                          isLabelVisible: _unreadNotificationsCount > 0,
                          label: Text('$_unreadNotificationsCount'),
                          child: const Icon(Icons.notifications_none_rounded),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Menu',
                        color: headColor,
                        onPressed: _showMobileMenu,
                        icon: const Icon(Icons.menu_rounded),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 42,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      children: [
                        for (final tab in visibleTabs)
                          tabItem(
                            tabLabels[tab]!,
                            _mobileFeedTabIndex == tab,
                            () => _activateMobileFeedTab(tab, animate: true),
                          ),
                        if (_currentBottomIndex == 0) ...[
                          tabItem('Ami(e)s', false, () => _handleBottomTap(1)),
                          tabItem('Défi 🏆', false, _openChallenge),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Menu mobile / web mobile : les mêmes fonctions que le menu du PC ──
  Future<void> _openChallenge() async {
    _isFeedVisible.value = false;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ChallengeScreen()));
    if (mounted) _isFeedVisible.value = true;
  }

  /// Découvrir : la vidéo du fil se met en pause (sinon son son continue derrière).
  Future<void> _openDiscover() async {
    _isFeedVisible.value = false;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TrendingScreen()));
    if (mounted) _isFeedVisible.value = true;
  }

  void _push(Widget page) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  void _showMobileMenu() {
    final lives = LiveRegistry.byUser.value.length;
    final rc = context.reem;

    Widget hero({
      required IconData icon,
      required String title,
      required String subtitle,
      required Gradient gradient,
      required VoidCallback onTap,
      String? badge,
    }) {
      return GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: Colors.white, size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    badge,
                    style: const TextStyle(
                      color: ReemColors.like,
                      fontWeight: FontWeight.w900,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white,
                size: 26,
              ),
            ],
          ),
        ),
      );
    }

    Widget card(IconData icon, String label, VoidCallback onTap, Color tint) {
      return Expanded(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
            decoration: BoxDecoration(
              color: rc.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: rc.border),
            ),
            child: Column(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: tint.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: tint, size: 25),
                ),
                const SizedBox(height: 9),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: rc.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget row(
      IconData icon,
      String label,
      String hint,
      VoidCallback onTap,
      Color tint,
    ) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: tint.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: tint, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: rc.text,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      hint,
                      style: TextStyle(color: rc.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: rc.textMuted),
            ],
          ),
        ),
      );
    }

    Widget section(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(2, 18, 2, 8),
      child: Text(
        t.toUpperCase(),
        style: TextStyle(
          color: rc.textMuted,
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
        ),
      ),
    );

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: rc.sidebar,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.58,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        void go(VoidCallback f) {
          Navigator.pop(ctx);
          f();
        }

        // Grande tuile (LIVE) : compacte, deux côte à côte
        Widget big(IconData icon, String title, String sub, List<Color> colors, VoidCallback onTap, {String? badge}) {
          return Expanded(
            child: GestureDetector(
              onTap: onTap,
              child: Container(
                height: 92,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [BoxShadow(color: colors.last.withOpacity(0.28), blurRadius: 12, offset: const Offset(0, 4))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Icon(icon, color: Colors.white, size: 26),
                        if (badge != null)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                            child: Text(badge, style: const TextStyle(color: ReemColors.like, fontWeight: FontWeight.w900, fontSize: 11)),
                          ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14.5)),
                        Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        // Petite icône de la grille (4 par ligne)
        Widget mini(IconData icon, String label, VoidCallback onTap, Color tint) {
          return GestureDetector(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: 74,
              child: Column(
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: tint.withOpacity(0.16),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: tint.withOpacity(0.28)),
                    ),
                    child: Icon(icon, color: tint, size: 27),
                  ),
                  const SizedBox(height: 6),
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                      style: TextStyle(color: rc.text, fontSize: 11.5, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          );
        }

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: rc.border, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    ShaderMask(
                      shaderCallback: (r) => ReemColors.gradient.createShader(r),
                      child: const Text('REEM',
                          style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => Navigator.pop(ctx),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(color: rc.surface, shape: BoxShape.circle),
                        child: Icon(Icons.close_rounded, color: rc.text, size: 19),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    big(Icons.sensors_rounded, 'Passer en LIVE', 'Caméra en direct',
                        const [ReemColors.like, Color(0xFFFF8A2B)], () => go(_openLiveCamera)),
                    const SizedBox(width: 10),
                    big(Icons.live_tv_rounded, 'Lives en cours',
                        lives > 0 ? 'Choisis un direct' : 'Aucun pour l’instant',
                        const [Color(0xFF5B2EC9), ReemColors.primary], () => go(() => _push(const LiveListScreen())),
                        badge: lives > 0 ? '$lives' : null),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  runSpacing: 14,
                  children: [
                    mini(Icons.movie_filter_rounded, 'Mini-dramas', () => go(() => _push(const MiniDramasScreen())), ReemColors.primary),
                    mini(Icons.local_fire_department_rounded, 'Tendances', () => go(_openTrending), ReemColors.accent),
                    mini(Icons.video_library_rounded, 'Studio', () => go(() => _push(const StudioScreen())), ReemColors.primary),
                    mini(Icons.auto_awesome_rounded, 'Effets', () => go(() => _push(const EffectsScreen())), const Color(0xFFE05CFF)),
                    mini(Icons.trending_up_rounded, 'Promouvoir', () => go(() => _push(const PromoteScreen())), ReemColors.accent),
                    mini(Icons.library_music_rounded, 'Musique', () => go(() => _push(const ReemMusicScreen(toCamera: true))), const Color(0xFFE05CFF)),
                    mini(Icons.toll_rounded, 'Pièces', () => go(() => _push(const CoinsScreen())), ReemColors.gold),
                    mini(Icons.storefront_rounded, 'Boutique', () => go(() => _push(const MarketScreen())), ReemColors.primary),
                  ],
                ),
                const SizedBox(height: 4),
                Center(
                  child: TextButton.icon(
                    onPressed: () => go(() => _push(const HelpScreen())),
                    icon: Icon(Icons.help_outline_rounded, color: rc.textMuted, size: 17),
                    label: Text('Aide et questions fréquentes',
                        style: TextStyle(color: rc.textMuted, fontWeight: FontWeight.w600, fontSize: 12.5)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showFollowedSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.reem.sidebar,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (context, controller) => Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: this.context.reem.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Comptes suivis',
                  style: TextStyle(
                    color: this.context.reem.text,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            Expanded(
              child: _followedUsers.isEmpty
                  ? Center(
                      child: Text(
                        _sessionManager.isAuthenticated
                            ? 'Tu ne suis personne pour le moment.'
                            : 'Connecte-toi pour voir tes abonnements.',
                        style: TextStyle(color: this.context.reem.textMuted),
                      ),
                    )
                  : ListView.builder(
                      controller: controller,
                      itemCount: _followedUsers.length,
                      itemBuilder: (context, i) {
                        final u = _followedUsers[i];
                        final live = LiveRegistry.of(
                          int.tryParse('${u['id']}'),
                        );
                        return ListTile(
                          leading: _followedAvatar(u, 22),
                          title: Text(
                            '${u['name'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: this.context.reem.text,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          trailing: live != null
                              ? Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: ReemColors.like,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'LIVE',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 12,
                                    ),
                                  ),
                                )
                              : Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: this.context.reem.surfaceHigh,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    'Voir',
                                    style: TextStyle(
                                      color: this.context.reem.text,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                          onTap: () {
                            Navigator.pop(ctx);
                            _openFollowedProfile(u);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileVideoPage(int tab) {
    if (tab == 0) return _buildCommunityGrid(overlayTop: true);
    final body = _buildMobilePagerBody(tab);
    // Pas de stories dans « Suivis » (elles restent dans « Ami(e)s » et dans Messages).
    if (tab != 1 || !_sessionManager.isAuthenticated) return body;

    final emptyTab = (tab == 1 ? _friendsVideos : _followingVideos).isEmpty;
    final top = MediaQuery.paddingOf(context).top + 92; // sous l’en-tête
    final others = [
      for (final g in _storyGroups)
        if (!g.isMe && (tab == 1 ? g.isFriend : !g.isFriend)) g,
    ];
    StoryGroup? mine;
    for (final g in _storyGroups) {
      if (g.isMe) mine = g;
    }

    void expand() {
      // Ouvre la rangée en surimpression, sans toucher à la page vidéo active.
      _storyMode[tab].value = 2;
    }

    // _storyP : 0 = première vidéo (grande ligne), 1 = vidéos suivantes (tout petit sur la vidéo)
    bool onScroll(ScrollNotification n) {
      if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
      if (n is ScrollMetricsNotification) return false;
      final vp = n.metrics.viewportDimension;
      if (vp <= 0) return false;
      final v = (n.metrics.pixels / vp).clamp(0.0, 1.0).toDouble();
      if ((v - _storyP[tab].value).abs() > 0.002) _storyP[tab].value = v;
      return false;
    }

    return ValueListenableBuilder<int>(
      valueListenable: _storyMode[tab],
      child: NotificationListener<ScrollNotification>(
        onNotification: onScroll,
        child: body,
      ),
      builder: (context, rawMode, pagerBody) {
        final collapsed = rawMode == 0 && !emptyTab;
        return ValueListenableBuilder<double>(
          valueListenable: _storyP[tab],
          builder: (context, pv, _) {
            final p = collapsed ? 1.0 : pv;
            const rowH = 118.0;
            final bandH = (top + rowH) * (1 - p);
            return Stack(
              children: [
                Column(
                  children: [
                    // Bandeau noir : grand sur la 1re vidéo, il rétrécit peu à peu quand on pousse vers le haut
                    Container(
                      height: bandH,
                      width: double.infinity,
                      decoration: const BoxDecoration(color: Colors.black),
                      clipBehavior: Clip.hardEdge,
                      child: bandH < 4
                          ? null
                          : OverflowBox(
                              alignment: Alignment.bottomCenter,
                              minHeight: 0,
                              maxHeight: top + rowH,
                              child: Opacity(
                                opacity: (1 - p * 1.4).clamp(0.0, 1.0),
                                child: Padding(
                                  padding: EdgeInsets.only(top: top),
                                  child: FeedStoriesHeader(
                                    groups: others,
                                    mine: mine,
                                    mode: 2,
                                    onOpen: _openStoryGroup,
                                    onOpenMine: () {
                                      final i = _storyGroups.indexWhere(
                                        (g) => g.isMe,
                                      );
                                      if (i >= 0) _openStoryViewer(i);
                                    },
                                    onAdd: _addStory,
                                    onExpand: expand,
                                    onCollapse: () => _storyMode[tab].value = 0,
                                    onLive: (live) => openLive(context, live),
                                  ),
                                ),
                              ),
                            ),
                    ),
                    Expanded(child: pagerBody!),
                  ],
                ),
                // Sur les vidéos suivantes : très petit, en haut à gauche, directement sur la vidéo
                if (p > 0.25 && rawMode != 2)
                  Positioned(
                    left: tab == 3 ? 0 : 14,
                    right: tab == 3 ? 0 : null,
                    top: top + 4,
                    child: Opacity(
                      opacity: ((p - 0.25) / 0.75).clamp(0.0, 1.0),
                      child: FeedStoriesMini(groups: others, onTap: expand),
                    ),
                  ),
                // L'aperçu s'ouvre au-dessus de la vidéo courante. La page du
                // fil ne bouge pas, et toute la rangée reste défilable à droite.
                if (p > 0.25 && rawMode == 2)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: top,
                    child: Material(
                      color: Colors.black.withOpacity(0.92),
                      elevation: 8,
                      child: FeedStoriesHeader(
                        groups: others,
                        mine: mine,
                        mode: 2,
                        onOpen: _openStoryGroup,
                        onOpenMine: () {
                          final i = _storyGroups.indexWhere((g) => g.isMe);
                          if (i >= 0) _openStoryViewer(i);
                        },
                        onAdd: _addStory,
                        onExpand: expand,
                        onCollapse: () => _storyMode[tab].value = 0,
                        onLive: (live) => openLive(context, live),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildMobilePagerBody(int tab) {
    final baseVideos = switch (tab) {
      0 => _exploreVideos,
      1 => _friendsVideos,
      3 => _followingVideos,
      _ => _videos,
    };
    final videos = (tab == 0 || tab == 2)
        ? _withPromos(_withShared(baseVideos))
        : baseVideos;
    final isLoading = switch (tab) {
      0 => _isLoadingExplore,
      1 => _friendsLoading && _friendsVideos.isEmpty,
      3 => _followingLoading && _followingVideos.isEmpty,
      _ => _isLoading,
    };
    if (isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF8F55FF)),
      );
    }
    if (videos.isEmpty)
      return _buildEmptyState(friends: tab == 1, following: tab == 3);

    final pager = PageView.builder(
      controller: _mobileVideoControllers[tab],
      scrollDirection: Axis.vertical,
      // Prépare la vidéo suivante (elle se charge avant qu'on arrive dessus)
      allowImplicitScrolling: true,
      onPageChanged: (index) {
        _mobileVideoIndices[tab] = index;
        if (tab == _mobileFeedTabIndex) _visibleVideoIndex.value = index;
        if (_storyMode[tab].value == 2) _storyMode[tab].value = 0;
        if (tab == 2 && index < videos.length && index >= videos.length - 3)
          _loadMoreVideos();
      },
      itemBuilder: (context, index) {
        final raw = _loopedAt('m$tab', videos, index);
        if (raw is Map && raw['__promo'] != null) {
          return FeedPromoItem(
            key: ValueKey('promo-$tab-$index-${raw['promo_key']}'),
            promo: Map<String, dynamic>.from(raw),
            feedVisible: _mobileTabVisibility[tab],
            visibleVideoIndex: _visibleVideoIndex,
            itemIndex: index,
          );
        }
        return VideoPlayerItem(
          isFeedItem: true,
          video: _toVideoModel(Map<String, dynamic>.from(raw as Map)),
          feedVisible: _mobileTabVisibility[tab],
          visibleVideoIndex: _visibleVideoIndex,
          itemIndex: index,
          onAutoNext: () {
            final pageController = _mobileVideoControllers[tab];
            if (!pageController.hasClients) return;
            pageController.nextPage(
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOut,
            );
          },
          showBackButton: false,
          preloadUrls: _preloadUrls(videos, index, 'm$tab'),
          onSwipeRight: () {
            final tabs = _visibleMobileTabIds;
            final at = tabs.indexOf(tab);
            if (at > 0) _activateMobileFeedTab(tabs[at - 1], animate: true);
          },
        );
      },
    );
    // Tirer vers le bas sur la première vidéo = actualiser (Amis, Suivis, Pour toi)
    if (tab == 0) return pager;
    return RefreshIndicator(
      color: const Color(0xFF8F55FF),
      backgroundColor: const Color(0xFF161026),
      displacement: 24,
      onRefresh: () async {
        if (tab == 1) {
          await Future.wait([_fetchFriendsVideos(), _fetchStories()]);
        } else if (tab == 3) {
          await Future.wait([_fetchFollowingVideos(), _fetchStories()]);
        } else {
          await _fetchVideos();
        }
      },
      child: pager,
    );
  }

  /// Adresses des 4 vidéos qui suivent celle-ci (préchargées en arrière-plan)
  // ── Défilement infini : à la fin de la liste on repart avec un NOUVEL ordre mélangé ──
  final Map<String, List<List<int>>> _loopCycles = {};
  final Map<String, int> _loopLens = {};
  final math.Random _loopRnd = math.Random();

  /// Vidéo affichée à la page [index] (cycle 0 = ordre reçu, cycles suivants = mélangés,
  /// sans jamais enchaîner deux fois la même vidéo d'affilée).
  dynamic _loopedAt(String key, List<dynamic> src, int index) {
    final n = src.length;
    if (n == 0) return null;
    if (index < n) return src[index];
    if (_loopLens[key] != n) {
      _loopLens[key] = n;
      _loopCycles[key] = [];
    }
    final cycles = _loopCycles[key]!;
    final c = index ~/ n; // >= 1
    while (cycles.length < c) {
      final perm = List<int>.generate(n, (i) => i)..shuffle(_loopRnd);
      final prevLast = cycles.isEmpty ? n - 1 : cycles.last.last;
      if (n > 1 && perm.first == prevLast) {
        final t = perm[0];
        perm[0] = perm[1];
        perm[1] = t;
      }
      cycles.add(perm);
    }
    return src[cycles[c - 1][index % n]];
  }

  void _resetLoop(String key) {
    _loopCycles.remove(key);
    _loopLens.remove(key);
  }

  List<String> _preloadUrls(
    List<dynamic> videos,
    int index, [
    String loopKey = '',
  ]) {
    final urls = <String>[];
    for (var i = index + 1; i < index + 8 && urls.length < 4; i++) {
      final raw = loopKey.isEmpty
          ? (i < videos.length ? videos[i] : null)
          : _loopedAt(loopKey, videos, i);
      if (raw is! Map || raw['__promo'] != null) continue;
      try {
        final url = _toVideoModel(Map<String, dynamic>.from(raw)).videoUrl;
        if (url.startsWith('http')) urls.add(url);
      } catch (_) {}
    }
    return urls;
  }

  Widget _buildDesktopContent() {
    switch (_desktopSection) {
      case 1:
        return _buildCommunityGrid(overlayTop: false);
      case 2:
      case 3:
        return Stack(
          children: [
            _buildFeedScreen(),
            Positioned(
              top: 14,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Text(
                    _desktopSection == 2 ? 'Suivis' : 'Amis',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      shadows: reemTextShadow,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      case 4:
      case 5:
        return MessagesScreen(
          onUnreadCountChanged: _updateUnreadNotificationsCount,
        );
      case 7:
        return _buildProfileScreen();
      default:
        // Grand écran : colonne « Découvrir » à droite de la vidéo.
        if (MediaQuery.sizeOf(context).width < 1400) return _buildFeedScreen();
        return Row(
          children: [
            Expanded(child: _buildFeedScreen()),
            Container(
              width: 300,
              padding: const EdgeInsets.all(20),
              color: context.reem.sidebar,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OutlinedButton.icon(
                    onPressed: _searchVideos,
                    icon: const Icon(Icons.search_rounded),
                    label: const Text('Rechercher sur Reem'),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: () => _openDiscover(),
                    icon: const Icon(Icons.local_fire_department_rounded),
                    label: const Text('Tendances'),
                  ),
                  const Spacer(),
                  Text(
                    'Reem… plus qu’une app, une communauté !',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.reem.textMuted, fontStyle: FontStyle.italic),
                  ),
                ],
              ),
            ),
          ],
        );
    }
  }

  Widget _buildFeedScreen({bool forceExplore = false}) {
    if (forceExplore ? _isLoadingExplore : _isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF8F55FF)),
      );
    }

    final List<dynamic> sourceVideos = forceExplore
        ? _exploreVideos
        : _currentBottomIndex == 1
        ? (_desktopSection == 2 ? _followingVideos : _friendsVideos)
        : _videos;

    if (!forceExplore && _currentBottomIndex == 1) {
      final loadingHere = _desktopSection == 2 ? _followingLoading : _friendsLoading;
      if (sourceVideos.isEmpty && loadingHere) {
        return const Center(
          child: CircularProgressIndicator(color: Color(0xFF8F55FF)),
        );
      }
    }

    if (sourceVideos.isEmpty) {
      final inBottom1 = !forceExplore && _currentBottomIndex == 1;
      return _buildEmptyState(
        friends: inBottom1 && _desktopSection != 2,
        following: inBottom1 && _desktopSection == 2,
      );
    }

    final shuffledVideos = (!forceExplore && _currentBottomIndex == 0)
        ? _withPromos(_withShared(sourceVideos))
        : List<dynamic>.from(sourceVideos);

    return RefreshIndicator(
      onRefresh: forceExplore
          ? _fetchExploreVideos
          : _currentBottomIndex == 1
          ? (_desktopSection == 2 ? _fetchFollowingVideos : _fetchFriendsVideos)
          : _fetchVideos,
      color: const Color(0xFF8F55FF),
      child: PageView.builder(
        controller: _feedPageController,
        scrollDirection: Axis.vertical,
        allowImplicitScrolling: true,
        onPageChanged: (index) {
          setState(() {
            _currentIndex = index;
            _visibleVideoIndex.value = index;
          });
          if (!forceExplore &&
              _currentBottomIndex == 0 &&
              index < shuffledVideos.length &&
              index >= shuffledVideos.length - 3) {
            _loadMoreVideos();
          }
        },
        itemBuilder: (context, index) {
          final loopKey =
              'd${forceExplore ? 'x' : _currentBottomIndex}-$_desktopSection';
          final video = _loopedAt(loopKey, shuffledVideos, index);
          if (video is Map && video['__promo'] != null) {
            return FeedPromoItem(
              key: ValueKey('promo-d-$index-${video['promo_key']}'),
              promo: Map<String, dynamic>.from(video),
              feedVisible: _isFeedVisible,
              visibleVideoIndex: _visibleVideoIndex,
              itemIndex: index,
            );
          }
          return VideoPlayerItem(
            isFeedItem: true,
            video: _toVideoModel(video),
            feedVisible: _isFeedVisible,
            visibleVideoIndex: _visibleVideoIndex,
            itemIndex: index,
            preloadUrls: _preloadUrls(shuffledVideos, index, loopKey),
            onAutoNext: _desktopNext,
            onNext: _desktopNext,
            onPrevious: index > 0 ? _desktopPrevious : null,
            showBackButton: false,
          );
        },
      ),
    );
  }

  void _desktopNext() {
    if (!_feedPageController.hasClients) return;
    _feedPageController.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOut,
    );
  }

  void _desktopPrevious() {
    if (!_feedPageController.hasClients) return;
    _feedPageController.previousPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOut,
    );
  }

  app_models.Video _toVideoModel(Map<String, dynamic> video) {
    final String rawPath = (video['video_path'] ?? '').toString();
    final String cleanPath = rawPath.replaceAll('\\', '/');
    final String serverBaseUrl = AuthService.baseUrl.replaceFirst(
      RegExp(r'/api$'),
      '',
    );
    final String fullVideoUrl = cleanPath.startsWith('http')
        ? cleanPath
        : '$serverBaseUrl${cleanPath.startsWith('/') ? '' : '/'}$cleanPath';

    return app_models.Video(
      id: video['id'],
      videoUrl: fullVideoUrl,
      title: video['title'] ?? '',
      description: video['description'],
      username: video['user'] != null ? video['user']['name'] : 'Anonyme',
      authorProfilePhotoUrl: video['user'] != null
          ? video['user']['profile_photo_path']?.toString()
          : null,
      isAuthorFollowed: video['author_is_followed'] == true,
      authorId: video['user'] != null ? video['user']['id'] ?? 0 : 0,
      likesCount: video['likes_count'] ?? 0,
      commentsCount: video['comments_count'] ?? 0,
      isLiked: video['liked_by_user'] ?? false,
      isFavorited: video['favorited_by_user'] ?? false,
      viewsCount: (video['views_count'] as num?)?.toInt() ?? 0,
      repostsCount: (video['reposts_count'] as num?)?.toInt() ?? 0,
      isReposted: video['reposted_by_user'] == true,
      isAuthorVerified:
          video['user'] != null &&
          (video['user']['is_verified'] == true ||
              video['user']['is_verified'] == 1),
      isAuthorCreator:
          video['user'] != null && video['user']['is_creator'] == true,
    );
  }

  Future<void> _openTrending() async {
    _isFeedVisible.value = false;
    for (final visibility in _mobileTabVisibility) {
      visibility.value = false;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TrendingScreen()),
    );
    if (!mounted) return;
    _isFeedVisible.value = true;
    if (_currentBottomIndex == 0 || _currentBottomIndex == 1) {
      _mobileTabVisibility[_mobileFeedTabIndex].value = true;
    }
  }

  Future<void> _searchVideos() async {
    _isFeedVisible.value = false;
    for (final visibility in _mobileTabVisibility) {
      visibility.value = false;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SearchScreen(
          initialVideos: _videos.whereType<Map>().map((video) => Map<String, dynamic>.from(video)).toList(),
        ),
      ),
    );

    if (!mounted) return;
    _isFeedVisible.value = true;
    if (_currentBottomIndex == 0 || _currentBottomIndex == 1) {
      _mobileTabVisibility[_mobileFeedTabIndex].value = true;
    }
  }

  Widget _buildProfileAvatar(Map<String, dynamic>? user) {
    String? photoPath = user?['profile_photo_path'];
    if (photoPath != null) {
      if (isAndroidPlatform &&
          (photoPath.contains('localhost') ||
              photoPath.contains('127.0.0.1'))) {
        photoPath = photoPath
            .replaceAll('localhost', '10.0.2.2')
            .replaceAll('127.0.0.1', '10.0.2.2');
      }
      if (!photoPath.startsWith('http')) {
        final domain = AuthService.baseUrl.replaceFirst(RegExp(r'/api$'), '');
        photoPath = domain + (photoPath.startsWith('/') ? '' : '/') + photoPath;
      }
    }

    return Stack(
      children: [
        Container(
          width: 100,
          height: 100,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.grey[800],
            border: Border.all(color: Colors.white, width: 2),
            image: photoPath != null
                ? DecorationImage(
                    image: NetworkImage(photoPath),
                    fit: BoxFit.cover,
                  )
                : null,
          ),
          child: _isUpdatingPhoto
              ? const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                )
              : (photoPath == null
                    ? const Icon(Icons.person, size: 60, color: Colors.white)
                    : null),
        ),
        Positioned(
          bottom: 0,
          right: 0,
          child: GestureDetector(
            onTap: _isUpdatingPhoto ? null : _showPhotoOptions,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.camera_alt,
                size: 18,
                color: Colors.black,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProfileScreen() {
    final user = _sessionManager.currentUser;
    final bool isGuest = !_sessionManager.isAuthenticated;

    if (isGuest) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.person_outline, size: 80, color: Colors.grey),
              const SizedBox(height: 24),
              Text(
                "Inscrivez-vous pour voir votre profil",
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: context.reem.text,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                "Créez un compte pour partager vos propres vidéos et interagir avec la communauté.",
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey, fontSize: 14),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AuthScreen()),
                    );
                  },
                  child: const Text("S'inscrire / Se connecter"),
                ),
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SettingsScreen(onLogout: _logout),
                  ),
                ),
                icon: const Icon(Icons.settings_outlined, size: 20),
                label: const Text('Paramètres'),
              ),
            ],
          ),
        ),
      );
    }

    final dynamic rawId = user?['id'];
    final int? myId = rawId is int ? rawId : int.tryParse('$rawId');
    if (myId != null) {
      return ProfileScreen(
        key: ValueKey('profil_${myId}_$_profileReloadVersion'),
        userId: myId,
        embedded: true,
        onLogout: _logout,
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const SizedBox(height: 80),

          _buildProfileAvatar(user),
          const SizedBox(height: 24),

          // Nom utilisateur
          Text(
            user?['name'] ?? 'Utilisateur',
            style: TextStyle(
              color: context.reem.text,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),

          // Email
          Text(
            user?['email'] ?? '',
            style: const TextStyle(color: Colors.grey, fontSize: 14),
          ),
          const SizedBox(height: 32),

          // Stats
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildStatColumn(_userVideos.length.toString(), 'Publications'),
              _buildStatColumn('0', 'Abonné(e)s'),
              _buildStatColumn('0', 'Abonnements'),
            ],
          ),
          const SizedBox(height: 32),

          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _profileTabIndex = 0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: BoxDecoration(
                      color: _profileTabIndex == 0
                          ? context.reem.text
                          : context.reem.border,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Publications',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _profileTabIndex == 0
                            ? Colors.black
                            : context.reem.text,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GestureDetector(
                  onTap: () {
                    setState(() => _profileTabIndex = 1);
                    if (_exploreVideos.isEmpty) {
                      _fetchExploreVideos();
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: BoxDecoration(
                      color: _profileTabIndex == 1
                          ? context.reem.text
                          : context.reem.border,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Explorer',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _profileTabIndex == 1
                            ? Colors.black
                            : context.reem.text,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          if (_profileTabIndex == 0) ...[
            _buildProfileList(
              title: 'Vos publications',
              items: _userVideos,
              isLoading: _isLoadingUserVideos,
            ),
          ] else ...[
            _buildProfileList(
              title: 'Vidéos aléatoires',
              items: _exploreVideos,
              isLoading: _isLoadingExplore,
            ),
          ],

          const SizedBox(height: 24),

          // Bouton Modifier le profil
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: context.reem.text,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () {
                // TODO: Implémenter la modification du profil
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Fonctionnalité à venir')),
                );
              },
              child: const Text(
                'Modifier le profil',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Bouton Déconnexion
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.red,
                side: const BorderSide(color: Colors.red),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: _logout,
              child: const Text(
                'Déconnexion',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatColumn(String value, String label) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.grey, fontSize: 12)),
      ],
    );
  }

  @override
  void dispose() {
    _forYouRetry?.cancel();
    _friendsRetry?.cancel();
    _followingRetry?.cancel();
    DeepLinkService.videoId.removeListener(_onDeepLink);
    DeepLinkService.seriesId.removeListener(_onSeriesDeepLink);
    _messagesRefreshSignal.dispose();
    _isFeedVisible.dispose();
    LiveRegistry.byUser.removeListener(_onLivesChanged);
    _visibleVideoIndex.dispose();
    _feedPageController.dispose();
    _secondaryHomeLoadTimer?.cancel();
    _mobileTabsController.dispose();
    for (final controller in _mobileVideoControllers) {
      controller.dispose();
    }
    for (final visibility in _mobileTabVisibility) {
      visibility.dispose();
    }
    super.dispose();
  }

  Widget _buildProfileList({
    required String title,
    required List<dynamic> items,
    required bool isLoading,
  }) {
    if (isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.redAccent),
      );
    }

    if (items.isEmpty) {
      return Column(
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Aucune vidéo trouvée.',
            style: TextStyle(color: Colors.grey),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 16),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: items.length,
          separatorBuilder: (_, __) => const Divider(color: Colors.white24),
          itemBuilder: (context, index) {
            final video = items[index];
            final String rawPath = video['video_path'] ?? '';
            final String cleanPath = rawPath.replaceAll('\\', '/');

            final String thumbnailPath = video['thumbnail_path'] ?? '';

            final String serverBaseUrl = AuthService.baseUrl.replaceFirst(
              RegExp(r'/api$'),
              '',
            );

            final String thumbnailUrl = thumbnailPath.startsWith('http')
                ? thumbnailPath
                : '$serverBaseUrl${thumbnailPath.startsWith('/') ? '' : '/'}$thumbnailPath';

            final String fullVideoUrl = cleanPath.startsWith('http')
                ? cleanPath
                : '$serverBaseUrl${cleanPath.startsWith('/') ? '' : '/'}$cleanPath';
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 100,
                  height: 60,
                  child: VideoThumbnail(
                    thumbnailUrl: thumbnailUrl,
                    videoUrl: fullVideoUrl,
                  ),
                ),
              ),
              title: Text(
                video['title'] ?? 'Sans titre',
                style: const TextStyle(color: Colors.white),
              ),
              subtitle: Text(
                video['description'] ?? '',
                style: const TextStyle(color: Colors.grey),
              ),
              trailing: Text(
                '${video['likes_count'] ?? 0} ❤',
                style: const TextStyle(color: Colors.white70),
              ),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => VideoPlayerItem(
                      video: app_models.Video(
                        id: video['id'],
                        videoUrl: fullVideoUrl,
                        title: video['title'] ?? '',
                        description: video['description'],
                        username: video['user'] != null
                            ? video['user']['name']
                            : 'Anonyme',
                        authorProfilePhotoUrl: video['user'] != null
                            ? video['user']['profile_photo_path']?.toString()
                            : null,
                        isAuthorFollowed: video['author_is_followed'] == true,
                        authorId: video['user'] != null
                            ? video['user']['id'] ?? 0
                            : 0,
                        likesCount: video['likes_count'] ?? 0,
                        commentsCount: video['comments_count'] ?? 0,
                        isLiked: video['liked_by_user'] ?? false,
                        isFavorited: video['favorited_by_user'] ?? false,
                      ),
                      feedVisible: _isFeedVisible,
                    ),
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }

  // Communauté : stories en haut, puis vidéos en grille, 2 par ligne (plus sur grand écran),
  // avec le compte, les j'aime et les commentaires sous chaque vidéo.
  Widget _buildCommunityGrid({required bool overlayTop}) {
    if (_isLoadingExplore && _exploreVideos.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_exploreVideos.isEmpty) return _buildEmptyState();

    const topPadding = 8.0;

    return Column(
      children: [
        SizedBox(
          height: overlayTop ? MediaQuery.paddingOf(context).top + 47 : 0,
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 1000
                  ? 4
                  : constraints.maxWidth >= 640
                  ? 3
                  : 2;
              return RefreshIndicator(
                onRefresh: () async {
                  await _fetchExploreVideos();
                  if (_sessionManager.isAuthenticated) await _fetchStories();
                },
                edgeOffset: topPadding,
                child: GridView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(10, topPadding, 10, 12 + MediaQuery.paddingOf(context).bottom),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.6,
                  ),
                  itemCount: _exploreVideos.length,
                  itemBuilder: (context, index) => _buildCommunityTile(
                    Map<String, dynamic>.from(_exploreVideos[index] as Map),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  String? _gridThumbnailUrl(Map<String, dynamic> video) {
    final raw = (video['thumbnail_path'] ?? '').toString();
    if (raw.isNotEmpty) return absoluteMediaUrl(raw);

    final path = (video['video_path'] ?? '').toString();
    if (path.contains('/video/upload/')) {
      return path
          .replaceFirst(
            '/video/upload/',
            '/video/upload/so_0,w_480,h_800,c_fill,q_auto/',
          )
          .replaceFirst(
            RegExp(r'\.(mp4|mov|avi|mkv|webm)$', caseSensitive: false),
            '.jpg',
          );
    }
    return null;
  }

  void _openGridVideo(Map<String, dynamic> video) {
    final visible = ValueNotifier<bool>(true);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          body: VideoPlayerItem(
            video: _toVideoModel(video),
            feedVisible: visible,
          ),
        ),
      ),
    ).then((_) => visible.dispose());
  }

  Widget _buildCommunityTile(Map<String, dynamic> video) {
    final thumbnail = _gridThumbnailUrl(video);
    final user = video['user'] is Map ? video['user'] as Map : const {};
    final name = (user['name'] ?? 'Anonyme').toString();
    final likes = video['likes_count'] ?? 0;
    final comments = video['comments_count'] ?? 0;

    return GestureDetector(
      onTap: () => _openGridVideo(video),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: context.reem.surface),
                  VideoThumbnail(
                    thumbnailUrl: thumbnail ?? '',
                    videoUrl: (video['video_path'] ?? '').toString(),
                  ),
                  const Center(
                    child: Icon(
                      Icons.play_circle_fill_rounded,
                      color: Colors.white70,
                      size: 42,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            '@$name',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: context.reem.text,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              const Icon(
                Icons.favorite_rounded,
                color: ReemColors.like,
                size: 15,
              ),
              const SizedBox(width: 4),
              Text(
                '$likes',
                style: TextStyle(
                  color: context.reem.textSecondary,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(width: 14),
              Icon(
                Icons.chat_bubble_rounded,
                color: context.reem.textMuted,
                size: 14,
              ),
              const SizedBox(width: 4),
              Text(
                '$comments',
                style: TextStyle(
                  color: context.reem.textSecondary,
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState({bool friends = false, bool following = false}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                gradient: ReemColors.gradient,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(
                friends
                    ? Icons.group_rounded
                    : (following
                          ? Icons.person_add_alt_1_rounded
                          : Icons.videocam_rounded),
                color: Colors.white,
                size: 38,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              friends
                  ? 'Pas encore de vidéos d’amis'
                  : (following
                        ? 'Rien à voir pour l’instant'
                        : 'Aucune vidéo disponible.'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.reem.text,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 22),
            if (!friends && !following)
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const UploadScreen(),
                    ),
                  ).then((_) => _fetchVideos());
                },
                icon: const Icon(Icons.add_rounded),
                label: const Text('Publier une vidéo'),
              ),
          ],
        ),
      ),
    );
  }
}

class _VideoSearchDelegate extends SearchDelegate<Map<String, dynamic>?> {
  final List<dynamic> videos;
  final String? token;
  String _requestedQuery = '';
  Future<List<dynamic>>? _resultsFuture;

  _VideoSearchDelegate(this.videos, this.token);

  Future<List<dynamic>> _searchEveryPage(String term) async {
    final results = <dynamic>[];
    var page = 1;
    var lastPage = 1;
    do {
      final uri = Uri.parse(
        '${AuthService.baseUrl}/videos',
      ).replace(queryParameters: {'search': term, 'page': '$page'});
      final response = await http.get(
        uri,
        headers: {
          'Accept': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
      );
      if (response.statusCode != 200) {
        throw Exception('La recherche est momentanément indisponible.');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        results.addAll((decoded['data'] as List<dynamic>?) ?? []);
        lastPage = int.tryParse('${decoded['last_page']}') ?? page;
      } else if (decoded is List<dynamic>) {
        results.addAll(decoded);
        lastPage = page;
      }
      page++;
    } while (page <= lastPage);
    return results;
  }

  Future<List<dynamic>> _results() {
    final term = query.trim();
    if (_requestedQuery != term || _resultsFuture == null) {
      _requestedQuery = term;
      _resultsFuture = _searchEveryPage(term);
    }
    return _resultsFuture!;
  }

  @override
  String get searchFieldLabel => 'Titre, description ou auteur';

  @override
  ThemeData appBarTheme(BuildContext context) => Theme.of(context).copyWith(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: const Color(0xFF0B0714),
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xFF0F0A1C),
      foregroundColor: Colors.white,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      hintStyle: TextStyle(color: Colors.white54),
      border: InputBorder.none,
    ),
  );

  @override
  List<Widget> buildActions(BuildContext context) => [
    if (query.isNotEmpty)
      IconButton(
        tooltip: 'Effacer',
        icon: const Icon(Icons.clear),
        onPressed: () => query = '',
      ),
  ];

  @override
  Widget? buildLeading(BuildContext context) => IconButton(
    tooltip: 'Retour',
    icon: const Icon(Icons.arrow_back),
    onPressed: () => close(context, null),
  );

  @override
  Widget buildResults(BuildContext context) {
    if (query.trim().isEmpty) {
      return const Center(
        child: Text(
          'Saisissez un nom ou un sujet.',
          style: TextStyle(color: Colors.white70),
        ),
      );
    }
    return FutureBuilder<List<dynamic>>(
      future: _results(),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Text(
              '${snapshot.error}',
              style: const TextStyle(color: Colors.white70),
            ),
          );
        }
        final matches = snapshot.data ?? [];
        if (matches.isEmpty) {
          return const Center(
            child: Text(
              'Aucune vidéo trouvée',
              style: TextStyle(color: Colors.white70),
            ),
          );
        }
        return ListView.separated(
          itemCount: matches.length,
          separatorBuilder: (_, __) =>
              const Divider(color: Colors.white12, height: 1),
          itemBuilder: (context, index) {
            final video = Map<String, dynamic>.from(matches[index] as Map);
            final author = video['user'] is Map
                ? video['user']['name']
                : 'Anonyme';
            final mediaUrl = _absoluteUrl(
              video['video_path'] ?? video['video_url'],
            );
            final thumbnailUrl = _absoluteUrl(video['thumbnail_path']);
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 8,
              ),
              leading: SizedBox(
                width: 68,
                height: 104,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: VideoThumbnail(
                    thumbnailUrl: thumbnailUrl,
                    videoUrl: mediaUrl,
                  ),
                ),
              ),
              title: Text(
                (video['title'] ?? 'Sans titre').toString(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                '@$author\n${(video['description'] ?? '').toString()}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60),
              ),
              onTap: () => close(context, video),
            );
          },
        );
      },
    );
  }

  @override
  Widget buildSuggestions(BuildContext context) {
    final term = query.trim().toLowerCase();
    if (term.isEmpty) return const SizedBox.shrink();
    final suggestions = videos.where((entry) {
      if (entry is! Map<String, dynamic>) return false;
      final author = entry['user'] is Map ? entry['user']['name'] : '';
      return '${entry['title'] ?? ''} ${entry['description'] ?? ''} $author'
          .toLowerCase()
          .contains(term);
    }).toList();
    if (suggestions.isEmpty) {
      return const Center(
        child: Text(
          'Appuyez sur Entrée pour rechercher toutes les vidéos.',
          style: TextStyle(color: Colors.white70),
        ),
      );
    }
    return ListView.builder(
      itemCount: suggestions.length,
      itemBuilder: (context, index) {
        final video = Map<String, dynamic>.from(suggestions[index] as Map);
        final mediaUrl = _absoluteUrl(
          video['video_path'] ?? video['video_url'],
        );
        return ListTile(
          leading: SizedBox(
            width: 52,
            height: 76,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: VideoThumbnail(
                thumbnailUrl: _absoluteUrl(video['thumbnail_path']),
                videoUrl: mediaUrl,
              ),
            ),
          ),
          title: Text(
            (video['title'] ?? 'Sans titre').toString(),
            style: const TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Appuyez pour ouvrir',
            style: TextStyle(color: Colors.white60),
          ),
          onTap: () => close(context, video),
        );
      },
    );
  }

  String _absoluteUrl(Object? rawValue) {
    final raw = rawValue?.toString() ?? '';
    if (raw.isEmpty || raw.startsWith('http')) return raw;
    final base = AuthService.baseUrl.replaceFirst(RegExp(r'/api$'), '');
    return '$base${raw.startsWith('/') ? '' : '/'}$raw';
  }
}
