import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../utils/platform_helper.dart';
import '../theme/reem_theme.dart';
import 'chat_screen.dart';
import 'drafts_screen.dart';
import 'edit_profile_screen.dart';
import 'photo_crop_screen.dart';
import 'photo_viewer_screen.dart';
import 'settings_screen.dart';
import 'connections_screen.dart';
import '../services/video_interaction_store.dart';
import 'package:file_picker/file_picker.dart';
import '../services/account_service.dart';
import '../widgets/account_dialogs.dart';
import '../utils/media_url.dart';
import '../utils/views_format.dart';
import 'auth_screen.dart';
// import 'package:image_picker/image_picker.dart'; // Commenté pour désactiver la sélection d'image
import '../models/video.dart' as app_models;
import '../services/auth_service.dart';
import '../services/session_manager.dart';
import '../services/story_registry.dart';
import '../services/user_service.dart';
import 'video_pager_screen.dart';
import '../widgets/reem_polish.dart';
import '../widgets/video_thumbnail.dart';
import '../screens/auth_screen.dart';

class ProfileScreen extends StatefulWidget {
  final int userId;

  /// true quand l'écran est l'onglet Profil de la navigation (sans barre du haut)
  final bool embedded;

  /// Déconnexion (proposée dans le menu de son propre profil)
  final VoidCallback? onLogout;

  const ProfileScreen({
    super.key,
    required this.userId,
    this.embedded = false,
    this.onLogout,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> with WidgetsBindingObserver {
  final SessionManager _sessionManager = SessionManager();
  final UserService _userService = UserService();

  Map<String, dynamic>? _profile;
  List<dynamic> _videos = [];
  List<dynamic> _likedVideos = [];
  List<dynamic> _repostedVideos = [];
  List<dynamic> _favoriteVideos = [];
  bool _isLoading = true;
  bool _isLoadingLikes = false;
  bool _isFollowLoading = false;
  bool _pulseFollow = false;
  bool _showProfileUpdatedBanner = false;
  Timer? _refreshTimer;
  bool _uploadingPhoto = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final cachedUser = _sessionManager.currentUser;
    if (cachedUser != null && '${cachedUser['id']}' == '${widget.userId}') {
      _profile = Map<String, dynamic>.from(cachedUser);
      _isLoading = false;
    }
    _loadProfile(silent: _profile != null);
    _trackProfileVisit();
    StoryRegistry.refresh(force: false);
    // Sur son propre profil : rafraîchit en silence (nouveaux abonnés, likes...)
    _refreshTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && _isOwnProfile && !_isLoading) _loadProfile(silent: true);
    });
  }

  Future<void> _trackProfileVisit() async {
    if (!_sessionManager.isAuthenticated || _isOwnProfile) return;
    try {
      await http.post(
        Uri.parse('${AuthService.baseUrl}/users/${widget.userId}/profile-view'),
        headers: {
          'Accept': 'application/json',
          'Authorization': 'Bearer ${_sessionManager.authToken}',
        },
      ).timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && !_isLoading) {
      _loadProfile(silent: true);
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _loadProfile({bool silent = false}) async {
    if (!silent) setState(() => _isLoading = true);
    _loadDrafts();
    final token = _sessionManager.authToken;

    final videosFuture = _userService.fetchUserVideos(
      widget.userId,
      token: token,
    );
    final profile = await _userService.fetchProfile(
      widget.userId,
      token: token,
    );

    if (!mounted) return;
    setState(() {
      // En rafraîchissement silencieux, on garde l'ancien contenu si le réseau échoue
      if (profile != null || !silent) _profile = profile;
      _isLoading = false;
    });

    final videos = await videosFuture;
    if (!mounted) return;
    setState(() {
      if (profile != null || videos.isNotEmpty || !silent) _videos = videos;
      _sortVideos();
    });

    _loadRepostedVideos();
    if (_isOwnProfile) {
      _loadLikedVideos(silent: true);
      _loadFavoriteVideos();
    }
  }

  Future<void> _loadRepostedVideos() async {
    final list = await _userService.fetchRepostedVideos(widget.userId, token: _sessionManager.authToken);
    if (mounted) setState(() => _repostedVideos = list);
  }

  Future<void> _loadFavoriteVideos() async {
    final list = await _userService.fetchFavoriteVideos(token: _sessionManager.authToken);
    if (mounted) setState(() => _favoriteVideos = list);
  }

  bool _isPinned(dynamic video) {
    if (video is! Map) return false;
    return video['pinned_at'] != null || video['is_pinned'] == true;
  }

  // Vidéos épinglées en premier (la plus récemment épinglée d'abord)
  void _sortVideos() {
    final pinned = _videos.where(_isPinned).toList()
      ..sort((a, b) => '${b['pinned_at']}'.compareTo('${a['pinned_at']}'));
    final others = _videos.where((v) => !_isPinned(v)).toList();
    _videos = [...pinned, ...others];
  }

  Future<void> _togglePin(Map<String, dynamic> video) async {
    final token = _sessionManager.authToken;
    if (token == null) return;

    final result = await _userService.togglePin(video['id'] as int, token);
    if (!mounted) return;

    if (result['ok'] == true) {
      final pinned = result['pinned'] == true;
      setState(() {
        video['is_pinned'] = pinned;
        video['pinned_at'] =
            pinned ? (result['pinned_at'] ?? DateTime.now().toIso8601String()) : null;
        _sortVideos();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(pinned ? 'Vidéo épinglée' : 'Vidéo désépinglée'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${result['message']}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _showVideoMenu(Map<String, dynamic> video) {
    final pinned = _isPinned(video);
    showModalBottomSheet(
      context: context,
      backgroundColor: context.reem.surface,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(pinned ? Icons.push_pin_outlined : Icons.push_pin, color: context.reem.text),
              title: Text(
                pinned ? 'Désépingler' : 'Épingler en haut du profil',
                style: TextStyle(color: context.reem.text),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _togglePin(video);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Supprimer', style: TextStyle(color: Colors.redAccent)),
              onTap: () {
                Navigator.pop(sheetContext);
                _deleteVideo(video['id']);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _handleProfileUpdated(Map<String, dynamic> updatedUser) {
    _sessionManager.setUser(updatedUser);
    setState(() {
      _profile = {...?_profile, ...updatedUser};
      _showProfileUpdatedBanner = true;
    });
    Future.delayed(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() => _showProfileUpdatedBanner = false);
    });
  }

  void _openEditProfileSheet() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EditProfileScreen(
          initialName: _profile?['name']?.toString() ?? '',
          initialUsername: _profile?['username']?.toString() ?? '',
          initialBio: _profile?['bio']?.toString() ?? '',
          initialWebsite: _profile?['website']?.toString() ?? '',
          initialPhotoUrl: _profile?['profile_photo_path']?.toString(),
          onProfileUpdated: _handleProfileUpdated,
        ),
      ),
    );
  }

  Future<void> _loadLikedVideos({bool silent = false}) async {
    if (!silent) setState(() => _isLoadingLikes = true);
    final token = _sessionManager.authToken;
    final likedVideos = await _userService.fetchLikedVideos(token: token);

    if (!mounted) return;
    setState(() {
      _likedVideos = likedVideos;
      _isLoadingLikes = false;
    });
  }

  Future<void> _toggleFollow() async {
    if (!_sessionManager.isAuthenticated) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AuthScreen()),
      );
      return;
    }

    setState(() => _isFollowLoading = true);
    final result = await _userService.toggleFollow(widget.userId, _sessionManager.authToken!);

    if (!mounted) return;
    if (result != null) {
      setState(() {
        _profile?['is_following'] = result['following'];
        _profile?['follows_me'] = result['follows_me'];
        _profile?['followers_count'] = result['followers_count'];
      });

      final bool followed = result['following'] == true;
      FollowCache.set(widget.userId, followed); // le petit « + » du fil se met à jour
      setState(() => _pulseFollow = true);
      Future.delayed(const Duration(milliseconds: 260), () {
        if (mounted) setState(() => _pulseFollow = false);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(followed ? (result['follows_me'] == true ? 'Vous êtes maintenant amis' : 'Vous êtes abonné') : 'Abonnement annulé'),
          backgroundColor: followed ? Colors.green : Colors.grey[800],
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Erreur réseau'), behavior: SnackBarBehavior.floating),
      );
    }

    setState(() => _isFollowLoading = false);
  }


  String? _convertPhotoUrl(String? photoPath) {
    if (photoPath == null) return null;
    if (isAndroidPlatform && (photoPath.contains('localhost') || photoPath.contains('127.0.0.1'))) {
      photoPath = photoPath.replaceAll('localhost', '10.0.2.2').replaceAll('127.0.0.1', '10.0.2.2');
    }
    if (!photoPath.startsWith('http')) {
      final domain = AuthService.baseUrl.replaceFirst(RegExp(r'/api$'), '');
      photoPath = domain + (photoPath.startsWith('/') ? '' : '/') + photoPath;
    }
    return photoPath;
  }

  String _profileHandle() {
    final username = _profile?['username']?.toString().trim();
    if (username != null && username.isNotEmpty) return '@$username';
    final name = _profile?['name']?.toString().trim() ?? 'utilisateur';
    final handle = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
    return '@${handle.isEmpty ? 'utilisateur' : handle}';
  }

  String _profileBio() {
    final bio = _profile?['bio']?.toString().trim();
    if (bio != null && bio.isNotEmpty) return bio;
    return '';
  }

  bool get _isOwnProfile {
    final currentUserId = _sessionManager.currentUser?['id'];
    return currentUserId != null && currentUserId == widget.userId;
  }

  String _compact(dynamic raw) {
    final value = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(value >= 10000000 ? 0 : 1)} M';
    if (value >= 10000) return '${(value / 1000).toStringAsFixed(value >= 100000 ? 0 : 1)} k';
    return '$value';
  }

  void _openConnections(String tab) {
    final username = (_profile?['username'] ?? '').toString();
    final name = (_profile?['name'] ?? '').toString();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ConnectionsScreen(
          userId: widget.userId,
          username: username.isNotEmpty ? '@$username' : name,
          isOwn: _isOwnProfile,
          initialTab: tab,
        ),
      ),
    );
  }

  Widget _buildStatColumn(String value, String label, {VoidCallback? onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
      width: 96,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            value,
            style: TextStyle(color: context.reem.text, fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 3),
          Text(label, style: TextStyle(color: context.reem.textMuted, fontSize: 12.5)),
        ],
      ),
    ));
  }

  Widget _statDivider() => Container(width: 1, height: 22, color: context.reem.border);

  void _showProfileMenu() {
    Widget item(IconData icon, String label, VoidCallback onTap, {Color? color}) {
      final tint = color ?? context.reem.text;
      return ListTile(
        leading: Icon(icon, color: tint),
        title: Text(label, style: TextStyle(color: tint)),
        onTap: () {
          Navigator.pop(context);
          onTap();
        },
      );
    }

    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              item(Icons.settings_outlined, 'Paramètres', () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => SettingsScreen(onLogout: widget.onLogout)),
                );
              }),
              item(Icons.edit_outlined, 'Modifier le profil', _openEditProfileSheet),
              item(Icons.drafts_outlined, 'Mes brouillons', () {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DraftsScreen()));
              }),
              item(Icons.camera_alt_outlined, 'Changer la photo de profil', _changePhotoQuick),
              item(Icons.lock_reset_rounded, 'Changer le mot de passe', () => showChangePasswordDialog(context)),
              item(Icons.refresh_rounded, 'Actualiser', () => _loadProfile(silent: true)),
              if (widget.onLogout != null)
                item(Icons.logout_rounded, 'Déconnexion', widget.onLogout!),
              const Divider(),
              item(Icons.delete_forever_rounded, 'Supprimer mon compte', () => showDeleteAccountDialog(context), color: ReemColors.like),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  void _openMessage() {
    if (!_sessionManager.isAuthenticated) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const AuthScreen()));
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          otherUserId: widget.userId,
          otherUserName: _profile?['name']?.toString() ?? 'Utilisateur',
        ),
      ),
    );
  }

  // Appui sur la photo : la voir en grand (avec « Changer la photo » sur son profil)
  // Cercle du profil : s'il y a une story, on choisit entre la story et la photo de profil
  Future<void> _onAvatarTap() async {
    if (!StoryRegistry.hasAny(widget.userId)) {
      _viewOrChangePhoto();
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        Widget tile(IconData icon, String label, String value) => ListTile(
              leading: Icon(icon, color: context.reem.text),
              title: Text(label, style: TextStyle(color: context.reem.text, fontWeight: FontWeight.w700)),
              onTap: () => Navigator.pop(sheetContext, value),
            );
        return SafeArea(
          child: Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: context.reem.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: context.reem.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                tile(Icons.auto_stories_rounded, 'Voir la story', 'story'),
                tile(Icons.account_circle_rounded, 'Voir la photo de profil', 'photo'),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || choice == null) return;
    if (choice == 'story') {
      await StoryRegistry.open(context, widget.userId);
    } else {
      _viewOrChangePhoto();
    }
  }

  void _viewOrChangePhoto() {
    final url = absoluteMediaUrl(_convertPhotoUrl(_profile?['profile_photo_path']?.toString()));
    if (url == null) {
      if (_isOwnProfile) _changePhotoQuick();
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PhotoViewerScreen(
          imageUrl: url,
          title: _profile?['name']?.toString(),
          onChange: _isOwnProfile ? _changePhotoQuick : null,
        ),
      ),
    );
  }

  // Choisir, recadrer puis envoyer une nouvelle photo de profil
  Future<void> _changePhotoQuick() async {
    if (!_isOwnProfile || _uploadingPhoto) return;
    final result = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    if (file.bytes == null) return;
    if (!mounted) return;

    // Recadrage avant l'envoi
    final cropped = await cropProfilePhoto(context, file.bytes!);
    if (cropped == null || !mounted) return;

    setState(() => _uploadingPhoto = true);
    try {
      final user = await AccountService().uploadPhoto(cropped, 'photo_profil.png');
      if (!mounted) return;
      setState(() => _profile = {...?_profile, ...user});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Photo de profil mise à jour.')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  bool _uploadingCover = false;

  Future<void> _changeCover({bool remove = false}) async {
    if (!_isOwnProfile || _uploadingCover) return;
    try {
      Map<String, dynamic> user;
      if (remove) {
        setState(() => _uploadingCover = true);
        user = await AccountService().deleteCover();
      } else {
        final result = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
        final file = result == null || result.files.isEmpty ? null : result.files.first;
        if (file?.bytes == null || !mounted) return;
        // Ajustement (déplacer, zoomer) avant la publication
        final cropped = await cropProfilePhoto(context, file!.bytes!, aspect: 3);
        if (cropped == null || !mounted) return;
        setState(() => _uploadingCover = true);
        user = await AccountService().uploadCover(cropped, 'couverture.png');
      }
      if (mounted) setState(() => _profile = {...?_profile, ...user});
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _uploadingCover = false);
    }
  }

  Widget _buildProfileHeader() {
    final String? cover = absoluteMediaUrl(_convertPhotoUrl(_profile?['cover_photo_path']));
    final String displayName = _profile?['name']?.toString() ?? 'Utilisateur';
    final String? photo = _convertPhotoUrl(_profile?['profile_photo_path']);
    final bool isFollowing = _profile?['is_following'] == true;
    final bool followsMe = _profile?['follows_me'] == true;
    final String followLabel = isFollowing
        ? (followsMe ? 'Amis' : 'Abonné(e)')
        : (followsMe ? 'Suivre en retour' : 'S’abonner');
    final String bio = _profileBio();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(builder: (context, box) {
        final bannerHeight = box.maxWidth / 3; // même forme que le recadrage
        return SizedBox(
          height: bannerHeight + 52,
          width: double.infinity,
          child: Stack(
            children: [
              GestureDetector(
                onTap: cover == null
                    ? null
                    : () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PhotoViewerScreen(imageUrl: cover, title: 'Photo de couverture'),
                          ),
                        ),
                child: Container(
                height: bannerHeight,
                width: double.infinity,
                foregroundDecoration: cover == null
                    ? null
                    : BoxDecoration(image: DecorationImage(image: NetworkImage(cover), fit: BoxFit.cover)),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [ReemColors.accent, ReemColors.pink, ReemColors.violetDeep],
                  ),
                ),
              )),
              if (_isOwnProfile)
                Positioned(
                  right: 8,
                  top: bannerHeight - 44,
                  child: Row(
                    children: [
                      if (cover != null && !_uploadingCover)
                        IconButton.filled(
                          tooltip: 'Supprimer la couverture',
                          style: IconButton.styleFrom(backgroundColor: Colors.black54),
                          onPressed: () => _changeCover(remove: true),
                          icon: const Icon(Icons.delete_outline, color: Colors.white, size: 18),
                        ),
                      IconButton.filled(
                        tooltip: 'Changer la couverture',
                        style: IconButton.styleFrom(backgroundColor: Colors.black54),
                        onPressed: _uploadingCover ? null : () => _changeCover(),
                        icon: _uploadingCover
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 18),
                      ),
                    ],
                  ),
                ),
              if (_isOwnProfile)
                Positioned(
                  right: 6,
                  top: 6,
                  child: IconButton(
                    tooltip: 'Menu',
                    icon: const Icon(Icons.settings_outlined, color: Colors.white, size: 28),
                    onPressed: _showProfileMenu,
                  ),
                ),
              Positioned(
                left: 16,
                bottom: 0,
                child: GestureDetector(
          onTap: _onAvatarTap,
          child: Stack(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: const BoxDecoration(shape: BoxShape.circle, gradient: ReemColors.gradient),
                child: CircleAvatar(
                  radius: 50,
                  backgroundColor: context.reem.surfaceHigh,
                  backgroundImage: absoluteMediaUrl(photo) != null ? NetworkImage(absoluteMediaUrl(photo)!) : null,
                  child: absoluteMediaUrl(photo) == null
                      ? Icon(Icons.person_rounded, color: context.reem.textSecondary, size: 48)
                      : null,
                ),
              ),
              if (_uploadingPhoto)
                const Positioned.fill(
                  child: ClipOval(
                    child: ColoredBox(
                      color: Colors.black54,
                      child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
                    ),
                  ),
                ),
              if (_isOwnProfile && !_uploadingPhoto)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: GestureDetector(
                    onTap: _changePhotoQuick,
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: ReemColors.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: context.reem.background, width: 3),
                      ),
                      child: const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 16),
                    ),
                  ),
                ),
            ],
          ),
        ),
              ),
            ],
          ),
        );
        }),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
          children: [
            Flexible(
              child: Text(
                displayName,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.reem.text, fontSize: 22, fontWeight: FontWeight.w800),
              ),
            ),
            UserBadges(
              verified: _profile?['is_verified'] == true || _profile?['is_verified'] == 1,
              creator: _profile?['is_creator'] == true,
              size: 20,
            ),
          ],
        )),
        const SizedBox(height: 3),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            _profileHandle(),
            style: TextStyle(color: context.reem.textMuted, fontSize: 13.5),
          ),
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildStatColumn(_compact(_profile?['following_count']), 'Suivis', onTap: () => _openConnections('following')),
            _statDivider(),
            _buildStatColumn(_compact(_profile?['followers_count']), 'Abonnés', onTap: () => _openConnections('followers')),
            _statDivider(),
            _buildStatColumn(_compact(_profile?['total_likes_count']), 'J’aime'),
          ],
        ),
        const SizedBox(height: 18),
        if (_isOwnProfile)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: _openEditProfileSheet,
                child: const Text('Éditer le profil'),
              ),
            ),
          )
        else
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedScale(
                scale: _pulseFollow ? 1.06 : 1.0,
                duration: const Duration(milliseconds: 180),
                child: SizedBox(
                  width: 210,
                  child: ElevatedButton.icon(
                    onPressed: _isFollowLoading ? null : _toggleFollow,
                    icon: _isFollowLoading
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Icon(isFollowing ? (followsMe ? Icons.group_rounded : Icons.check_rounded) : Icons.person_add_alt_1_rounded, size: 19),
                    label: Text(followLabel),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isFollowing ? context.reem.text.withValues(alpha: 0.1) : ReemColors.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Material(
                color: context.reem.text.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _openMessage,
                  child: Padding(
                    padding: EdgeInsets.all(13),
                    child: Icon(Icons.send_rounded, color: context.reem.text, size: 20),
                  ),
                ),
              ),
            ],
          ),
        if (bio.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Text(
              bio,
              style: TextStyle(color: context.reem.textSecondary, fontSize: 14, height: 1.4),
            ),
          ),
        if (_showProfileUpdatedBanner)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFF1F9D63).withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_circle_rounded, color: (context.isDarkMode ? const Color(0xFF3DDC97) : const Color(0xFF1B8A5A)), size: 18),
                  SizedBox(width: 8),
                  Text('Profil mis à jour', style: TextStyle(color: (context.isDarkMode ? const Color(0xFF3DDC97) : const Color(0xFF1B8A5A)), fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        const SizedBox(height: 10),
      ],
    );
  }

  String _serverBaseUrl() {
    return AuthService.baseUrl.replaceFirst(RegExp(r'/api$'), '');
  }

  String _videoThumbnailUrl(Map<String, dynamic> video) {
    final String thumbnailPath = video['thumbnail_path'] ?? '';
    if (thumbnailPath.isEmpty) return '';
    if (thumbnailPath.startsWith('http')) return thumbnailPath;
    return '${_serverBaseUrl()}${thumbnailPath.startsWith('/') ? '' : '/'}$thumbnailPath';
  }

  Widget _buildVideoThumbnail(String thumbnailUrl, String videoUrl) {
    return VideoThumbnail(
      thumbnailUrl: thumbnailUrl,
      videoUrl: videoUrl,
    );
  }

  String _videoMediaUrl(Map<String, dynamic> video) {
    final String rawPath = (video['video_url'] ?? video['video_path'] ?? '').toString();
    if (rawPath.isEmpty) return '';
    if (rawPath.startsWith('http')) return rawPath;
    return '${_serverBaseUrl()}${rawPath.startsWith('/') ? '' : '/'}$rawPath';
  }

  app_models.Video _buildVideoModel(Map<String, dynamic> video) {
    final Map<String, dynamic> copy = Map<String, dynamic>.from(video);
    final String mediaUrl = _videoMediaUrl(copy);
    if (mediaUrl.isNotEmpty) {
      copy['video_url'] = mediaUrl;
    }
    return app_models.Video.fromJson(copy);
  }

  Future<void> _deleteVideo(int videoId) async {
    if (!_sessionManager.isAuthenticated || _sessionManager.authToken == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connectez-vous pour supprimer une vidéo.'), behavior: SnackBarBehavior.floating),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer cette vidéo ?'),
        content: const Text('Cette action est définitive.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final success = await _userService.deleteVideo(videoId, _sessionManager.authToken!);
    if (!mounted) return;

    if (success) {
      setState(() {
        _videos.removeWhere((video) => video['id'] == videoId);
        _likedVideos.removeWhere((video) => video['id'] == videoId);
        _repostedVideos.removeWhere((video) => video['id'] == videoId);
        _favoriteVideos.removeWhere((video) => video['id'] == videoId);
        if (_profile != null && _profile!['videos_count'] != null) {
          _profile!['videos_count'] = (_profile!['videos_count'] as int) - 1;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vidéo supprimée.'), behavior: SnackBarBehavior.floating),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Impossible de supprimer la vidéo.'), behavior: SnackBarBehavior.floating),
      );
    }
  }

  List<dynamic> _drafts = [];

  /// Brouillons du membre : affichés en tête de sa grille, seulement s'il y en a.
  Future<void> _loadDrafts() async {
    if (!_isOwnProfile) return;
    try {
      final res = await http.get(
        Uri.parse('${AuthService.baseUrl}/drafts'),
        headers: {'Authorization': 'Bearer ${_sessionManager.authToken}', 'Accept': 'application/json'},
      );
      if (res.statusCode != 200) return;
      final data = jsonDecode(res.body)['data'] as List;
      if (mounted) setState(() => _drafts = data);
    } catch (_) {}
  }

  Widget _draftsTile() {
    final thumb = _videoThumbnailUrl(Map<String, dynamic>.from(_drafts.first as Map));
    return GestureDetector(
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DraftsScreen()));
        await _loadProfile(silent: true);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: context.reem.surfaceHigh),
          if (thumb != null && thumb.toString().isNotEmpty)
            Image.network(thumb.toString(), fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()),
          Container(color: Colors.black45),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.drafts_rounded, color: Colors.white, size: 30),
              const SizedBox(height: 4),
              Text('Brouillons (${_drafts.length})', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVideosGrid(List<dynamic> videos, {required String emptyMessage, bool showOwnerMenu = false}) {
    final extra = showOwnerMenu && _drafts.isNotEmpty ? 1 : 0;
    if (videos.isEmpty && extra == 0) {
      return RefreshIndicator(
        onRefresh: () => _loadProfile(silent: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const SizedBox(height: 100),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  emptyMessage,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 1100
            ? 5
            : constraints.maxWidth >= 760
                ? 4
                : 3;
        return RefreshIndicator(
          onRefresh: () => _loadProfile(silent: true),
          child: GridView.builder(
            padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: videos.length + extra,
            // Grandes vignettes pleine largeur façon TikTok, 3 par ligne
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 2,
              mainAxisSpacing: 2,
              childAspectRatio: 0.7,
            ),
            itemBuilder: (context, index) {
              if (index < extra) return _draftsTile();
              final video = videos[index - extra] as Map<String, dynamic>;
              final thumbnailUrl = _videoThumbnailUrl(video);
              final String mediaUrl = _videoMediaUrl(video);
              final pinned = _isPinned(video);
              return GestureDetector(
                onTap: mediaUrl.isEmpty
                    ? null
                    : () {
                        // Toutes les vidéos de la grille : on peut défiler vers les suivantes
                        final playable = <app_models.Video>[];
                        var start = 0;
                        for (final raw in videos) {
                          final map = raw as Map<String, dynamic>;
                          if (_videoMediaUrl(map).isEmpty) continue;
                          if (identical(map, video)) start = playable.length;
                          playable.add(_buildVideoModel(map));
                        }
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => VideoPagerScreen(
                              videos: playable,
                              initialIndex: start,
                              profileUserId: widget.userId,
                            ),
                          ),
                        );
                      },
                onLongPress: showOwnerMenu ? () => _showVideoMenu(video) : null,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(color: const Color(0xFF150E26)),
                    Positioned.fill(child: _buildVideoThumbnail(thumbnailUrl, mediaUrl)),
                    // Dégradé bas pour lire le compteur
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 56,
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
                    if (pinned)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.redAccent,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.push_pin, color: context.reem.text, size: 11),
                              SizedBox(width: 3),
                              Text('Épinglé',
                                  style: TextStyle(color: context.reem.text, fontSize: 10, fontWeight: FontWeight.w700)),
                            ],
                          ),
                        ),
                      ),
                    if (showOwnerMenu)
                      Positioned(
                        top: 2,
                        right: 2,
                        child: GestureDetector(
                          onTap: () => _showVideoMenu(video),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.more_vert, color: Colors.white, size: 20),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: Row(
                        children: [
                          const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 18),
                          const SizedBox(width: 1),
                          Text(
                            compactViews(viewsOf(video)),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              shadows: [Shadow(color: Colors.black54, blurRadius: 3)],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.reem.background,
      appBar: widget.embedded ? null : AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text('Profil', style: TextStyle(color: context.reem.text, fontWeight: FontWeight.w600, letterSpacing: 0.2)),
        iconTheme: IconThemeData(color: context.reem.text),
        actions: [
          IconButton(
            icon: Icon(Icons.more_horiz, color: context.reem.textSecondary),
            onPressed: _isOwnProfile ? _showProfileMenu : null,
          ),
        ],
      ),
      body: _wideCenter(_isLoading
          ? const Center(child: CircularProgressIndicator())
          : _profile == null
              ? Center(child: Text('Impossible de charger le profil', style: TextStyle(color: context.reem.text)))
              : DefaultTabController(
                  length: _isOwnProfile ? 4 : 2,
                  child: NestedScrollView(
                    headerSliverBuilder: (context, innerBoxIsScrolled) => [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _buildProfileHeader(),
                        ),
                      ),
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _ProfileTabsDelegate(
                      Container(
                        color: context.reem.background,
                        child: TabBar(
                          indicatorColor: ReemColors.primary,
                          indicatorWeight: 3,
                          indicatorSize: TabBarIndicatorSize.tab,
                          dividerColor: context.reem.border,
                          labelColor: context.reem.text,
                          unselectedLabelColor: context.reem.textMuted,
                          tabs: [
                            const Tab(icon: Icon(Icons.grid_view_rounded), height: 46),
                            const Tab(icon: Icon(Icons.repeat_rounded), height: 46),
                            if (_isOwnProfile) const Tab(icon: Icon(Icons.bookmark_border_rounded), height: 46),
                            if (_isOwnProfile) const Tab(icon: Icon(Icons.favorite_border_rounded), height: 46),
                          ],
                        ),
                      ),
                        ),
                      ),
                    ],
                    body: TabBarView(
                          children: [
                            Padding(
                              padding: EdgeInsets.zero,
                              child: _buildVideosGrid(
                                _videos,
                                emptyMessage: _isOwnProfile
                                    ? 'Vous n’avez pas encore publié de vidéos.'
                                    : 'Aucune vidéo trouvée.',
                                showOwnerMenu: _isOwnProfile,
                              ),
                            ),
                            _buildVideosGrid(
                              _repostedVideos,
                              emptyMessage: (_isOwnProfile
                                      ? 'Les vidéos que tu repartages apparaissent ici.'
                                      : 'Aucun repartage.') +
                                  (UserService.lastListError?.startsWith('Repartages') == true
                                      ? '\n(${UserService.lastListError})'
                                      : ''),
                            ),
                            if (_isOwnProfile)
                              _buildVideosGrid(
                                _favoriteVideos,
                                emptyMessage: 'Tes vidéos en favoris apparaissent ici (visibles par toi seul).' +
                                    (UserService.lastListError?.startsWith('Favoris') == true
                                        ? '\n(${UserService.lastListError})'
                                        : ''),
                              ),
                            if (_isOwnProfile)
                              _isLoadingLikes
                                  ? const Center(child: CircularProgressIndicator())
                                  : _buildVideosGrid(
                                      _likedVideos,
                                      emptyMessage: 'Vous n’avez pas encore aimé de vidéos.',
                                    ),
                          ],
                        ),
                  ),
                )),
    );
  }

  /// Sur ordinateur, le contenu reste centré (pas de vidéos géantes)
  Widget _wideCenter(Widget child) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: child,
      ),
    );
  }
}

/// Colle la barre d'onglets (Publications / Aimés) en haut pendant le défilement.
class _ProfileTabsDelegate extends SliverPersistentHeaderDelegate {
  _ProfileTabsDelegate(this.child);

  final Widget child;

  @override
  double get minExtent => 47;

  @override
  double get maxExtent => 47;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => child;

  @override
  bool shouldRebuild(covariant _ProfileTabsDelegate oldDelegate) => true;
}
