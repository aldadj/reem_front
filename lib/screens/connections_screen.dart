import 'dart:async';

import 'package:flutter/material.dart';

import '../services/session_manager.dart';
import '../services/user_service.dart';
import '../services/video_interaction_store.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import '../widgets/story_ring.dart';
import 'login_screen.dart';
import 'profile_screen.dart';

/// Listes façon TikTok : Suivis / Abonnés / Amis / Suggestions.
/// Mon profil : 4 onglets + recherche + « Suivre en retour ».
/// Profil d'un autre : 3 onglets (Suivis, Abonnés, Suggestions).
class ConnectionsScreen extends StatefulWidget {
  const ConnectionsScreen({
    super.key,
    required this.userId,
    required this.username,
    required this.isOwn,
    this.initialTab = 'following',
  });

  final int userId;
  final String username;
  final bool isOwn;
  final String initialTab; // following | followers | friends | suggested

  @override
  State<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

class _ConnectionsScreenState extends State<ConnectionsScreen> with SingleTickerProviderStateMixin {
  final SessionManager _session = SessionManager();
  final UserService _service = UserService();
  final TextEditingController _search = TextEditingController();
  late final List<String> _types;
  late final TabController _tabs;
  Timer? _debounce;

  final Map<String, List<Map<String, dynamic>>?> _data = {};
  final Set<String> _loading = {};
  Map<String, dynamic> _counts = {};
  final Map<int, bool> _following = {};

  @override
  void initState() {
    super.initState();
    _types = widget.isOwn
        ? ['following', 'followers', 'friends', 'suggested']
        : ['following', 'followers', 'suggested'];
    final start = _types.indexOf(widget.initialTab);
    _tabs = TabController(length: _types.length, vsync: this, initialIndex: start < 0 ? 0 : start);
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) _load(_types[_tabs.index]);
    });
    _load(_types[_tabs.index]);
    // Les compteurs des autres onglets s'affichent dès l'ouverture
    for (final t in _types) {
      if (t != _types[_tabs.index] && t != 'suggested') _load(t, silent: true);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load(String type, {bool silent = false, bool force = false}) async {
    if (!force && (_data.containsKey(type) && _data[type] != null || _loading.contains(type))) return;
    if (!silent) setState(() => _loading.add(type));
    _loading.add(type);
    final result = await _service.fetchConnections(
      widget.userId,
      type,
      token: _session.authToken,
      query: widget.isOwn ? _search.text : '',
    );
    if (!mounted) return;
    setState(() {
      _loading.remove(type);
      if (result == null) {
        _data[type] = null;
      } else {
        final counts = result['counts'];
        if (counts is Map) _counts = Map<String, dynamic>.from(counts);
        final raw = result['users'];
        _data[type] = raw is List ? raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() : [];
      }
    });
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      _data.clear();
      _load(_types[_tabs.index], force: true);
    });
  }

  bool _isFollowing(Map<String, dynamic> u) {
    final id = int.tryParse('${u['id']}') ?? -1;
    return _following[id] ?? FollowCache.stateOf(id) ?? u['is_following'] == true;
  }

  Future<void> _toggle(Map<String, dynamic> u) async {
    if (!_session.isAuthenticated) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginScreen()));
      return;
    }
    final id = int.tryParse('${u['id']}');
    if (id == null) return;
    final result = await _service.toggleFollow(id, _session.authToken!);
    if (!mounted || result == null) return;
    final now = result['following'] == true;
    FollowCache.set(id, now);
    setState(() => _following[id] = now);
  }

  String _label(String type) {
    final n = _counts[type];
    switch (type) {
      case 'following':
        return 'Suivis ${n ?? ''}'.trim();
      case 'followers':
        return 'Abonnés ${n ?? ''}'.trim();
      case 'friends':
        return 'Amis ${n ?? ''}'.trim();
      default:
        return 'Suggestions';
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = context.reem;
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text(
          widget.username.isNotEmpty ? widget.username : 'Profil',
          style: TextStyle(color: r.text, fontWeight: FontWeight.w800, fontSize: 17),
        ),
        bottom: TabBar(
          controller: _tabs,
          isScrollable: false,
          indicatorColor: ReemColors.primary,
          labelColor: r.text,
          unselectedLabelColor: r.textMuted,
          labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          tabs: [for (final t in _types) Tab(text: _label(t))],
        ),
      ),
      body: Column(
        children: [
          if (widget.isOwn)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: TextField(
                controller: _search,
                onChanged: _onSearch,
                style: TextStyle(color: r.text),
                decoration: InputDecoration(
                  hintText: 'Rechercher des utilisateurs',
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: r.surfaceHigh,
                  contentPadding: const EdgeInsets.symmetric(vertical: 0),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                ),
              ),
            ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [for (final t in _types) _list(t)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(String type) {
    final r = context.reem;
    if (_loading.contains(type) && _data[type] == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final users = _data[type];
    if (users == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Chargement impossible pour le moment.', style: TextStyle(color: r.textMuted)),
            TextButton(onPressed: () => _load(type, force: true), child: const Text('Réessayer')),
          ],
        ),
      );
    }
    if (users.isEmpty) {
      final text = _search.text.trim().isNotEmpty
          ? 'Aucun résultat.'
          : switch (type) {
              'following' => 'Aucun compte suivi pour l’instant.',
              'followers' => 'Aucun abonné pour l’instant.',
              'friends' => 'Aucun ami pour l’instant. Les amis sont les comptes que tu suis et qui te suivent aussi.',
              _ => 'Aucune suggestion pour l’instant.',
            };
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: r.textMuted)),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(type, force: true),
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 24),
        itemCount: users.length,
        itemBuilder: (context, i) => _row(users[i], type),
      ),
    );
  }

  Widget _row(Map<String, dynamic> u, String type) {
    final r = context.reem;
    final photo = absoluteMediaUrl(u['profile_photo_path']?.toString());
    final name = '${u['name'] ?? ''}';
    final username = '${u['username'] ?? ''}';
    final isMe = u['is_me'] == true;
    final following = _isFollowing(u);
    final followsMe = u['follows_me'] == true;
    final friends = following && followsMe;

    String btn;
    if (friends) {
      btn = 'Amis';
    } else if (following) {
      btn = 'Suivi(e)';
    } else if (followsMe) {
      btn = 'Suivre en retour';
    } else {
      btn = 'Suivre';
    }
    final primary = !following;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: () {
        final id = int.tryParse('${u['id']}');
        if (id == null) return;
        Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(userId: id)));
      },
      leading: StoryRing(
        userId: int.tryParse('${u['id']}'),
        child: CircleAvatar(
          radius: 26,
          backgroundColor: r.surfaceHigh,
          backgroundImage: photo != null ? NetworkImage(photo) : null,
          child: photo == null
              ? Text(name.isNotEmpty ? name[0].toUpperCase() : '?', style: TextStyle(color: r.text, fontWeight: FontWeight.w700))
              : null,
        ),
      ),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: r.text, fontWeight: FontWeight.w800)),
      subtitle: Text(
        username.isNotEmpty ? '@$username' : '',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: r.textMuted, fontSize: 12.5),
      ),
      trailing: isMe
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 34,
                  child: ElevatedButton(
                    onPressed: () => _toggle(u),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      elevation: 0,
                      backgroundColor: primary ? ReemColors.primary : r.surfaceHigh,
                      foregroundColor: primary ? Colors.white : r.text,
                    ),
                    child: Text(btn, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  ),
                ),
                if (widget.isOwn)
                  IconButton(
                    icon: Icon(Icons.more_horiz_rounded, color: r.textMuted),
                    onPressed: () => _menu(u),
                  ),
              ],
            ),
    );
  }

  void _menu(Map<String, dynamic> u) {
    final following = _isFollowing(u);
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: const Text('Voir le profil'),
              onTap: () {
                Navigator.pop(ctx);
                final id = int.tryParse('${u['id']}');
                if (id != null) Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(userId: id)));
              },
            ),
            if (following)
              ListTile(
                leading: const Icon(Icons.person_remove_alt_1_outlined),
                title: const Text('Ne plus suivre'),
                onTap: () {
                  Navigator.pop(ctx);
                  _toggle(u);
                },
              ),
          ],
        ),
      ),
    );
  }
}
