import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_settings.dart';
import '../services/inbox_service.dart';
import '../services/session_manager.dart';
import '../services/story_service.dart';
import 'story_viewer_screen.dart';
import 'upload_screen.dart';
import '../theme/reem_theme.dart';
import '../utils/date_labels.dart';
import '../utils/media_url.dart';
import 'chat_screen.dart';
import 'login_screen.dart';
import 'profile_screen.dart';
import 'video_viewer_screen.dart';

/// both = ancien écran à deux onglets (mobile) ; conversations / notifications = panneau latéral (PC)
enum MessagesMode { both, conversations, notifications }

class MessagesScreen extends StatefulWidget {
  final ValueChanged<int>? onUnreadCountChanged;
  final MessagesMode mode;

  /// Panneau latéral : fermer (croix) et agrandir (plein écran, facultatif)
  final VoidCallback? onClose;
  final VoidCallback? onExpand;

  /// Espace réservé en bas pour la barre de navigation flottante.
  final double bottomInset;
  final ValueListenable<int>? refreshSignal;

  const MessagesScreen({
    super.key,
    this.onUnreadCountChanged,
    this.bottomInset = 0,
    this.mode = MessagesMode.both,
    this.onClose,
    this.onExpand,
    this.refreshSignal,
  });

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  final SessionManager _session = SessionManager();
  final InboxService _inbox = InboxService();

  final TextEditingController _search = TextEditingController();
  String _query = '';
  Timer? _searchDebounce;
  bool _onlyUnread = false;
  bool _showArchived = false;
  bool _showArchivedConversations = false;
  String _notifFilter = 'all'; // all | like | comment | mention | follow

  bool _isLoading = true;
  List<dynamic> _notifications = [];
  List<dynamic> _archivedNotifications = [];
  List<dynamic> _conversations = [];
  List<StoryGroup> _stories = [];

  Future<void> _loadStories() async {
    try {
      final groups = await StoryService().fetchStories();
      if (mounted) setState(() => _stories = groups);
    } catch (_) {} // les messages restent utilisables sans les stories
  }

  Future<void> _openStory(StoryGroup group) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StoryViewerScreen(groups: _stories, startGroup: _stories.indexOf(group)),
    ));
    await _loadStories();
  }

  Future<void> _newStory() async {
    final posted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const UploadScreen(storyMode: true)),
    );
    if (posted == true) await _loadStories();
  }

  Widget _storyCircle(String label, String? photo, {required bool ring, required VoidCallback onTap, bool add = false}) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 76,
        child: Column(
          children: [
            Stack(
              children: [
                _RingAvatar(url: photo, name: label, radius: 28, ring: ring),
                if (add)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      onTap: _newStory,
                      child: const CircleAvatar(
                        radius: 10,
                        backgroundColor: ReemColors.primary,
                        child: Icon(Icons.add, size: 15, color: Colors.white),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.reem.text, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  /// Ligne de stories de la maquette : « Ma story », puis les autres.
  Widget _storyRow() {
    final mine = _stories.where((g) => g.isMe && g.stories.isNotEmpty).toList();
    final me = _stories.where((g) => g.isMe).toList();
    return SizedBox(
      height: 92,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          _storyCircle(
            'Ma story',
            me.isEmpty ? null : me.first.photo,
            ring: mine.isNotEmpty,
            add: true,
            onTap: mine.isEmpty ? _newStory : () => _openStory(mine.first),
          ),
          for (final g in _stories.where((g) => !g.isMe && g.stories.isNotEmpty))
            _storyCircle(g.name, g.photo, ring: g.hasUnseen, onTap: () => _openStory(g)),
        ],
      ),
    );
  }
  List<dynamic> _archivedConversations = [];

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_refreshFromNavigation);
    _loadData(showSpinner: true);
  }

  @override
  void didUpdateWidget(covariant MessagesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_refreshFromNavigation);
      widget.refreshSignal?.addListener(_refreshFromNavigation);
    }
  }

  void _refreshFromNavigation() => _loadData();

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_refreshFromNavigation);
    _searchDebounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // DONNÉES
  // ---------------------------------------------------------------------------

  Future<void> _loadData({bool showSpinner = false}) async {
    if (!_session.isAuthenticated) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    if (showSpinner && mounted) setState(() => _isLoading = true);

    _loadStories();
    final results = await Future.wait([
      _inbox.fetchNotifications(),
      _inbox.fetchNotifications(archived: true),
      _inbox.fetchConversations(),
      _inbox.fetchConversations(archived: true),
    ]);
    if (!mounted) return;
    setState(() {
      // On n'affiche que les types de notifications choisis dans les Paramètres
      _notifications = results[0]
          .where(
            (n) => AppSettings.instance.allowsNotificationType('${n['type']}'),
          )
          .toList();
      _archivedNotifications = results[1]
          .where(
            (n) => AppSettings.instance.allowsNotificationType('${n['type']}'),
          )
          .toList();
      _conversations = results[2];
      _archivedConversations = results[3];
      _isLoading = false;
    });
    _publishUnread();
  }

  int get _unreadMessages => _conversations.fold<int>(
    0,
    (sum, c) => sum + (_asInt(c['unread_count']) ?? 0),
  );

  int get _unreadCount =>
      _notifications.where((n) => n['read_at'] == null).length;

  void _publishUnread() => widget.onUnreadCountChanged?.call(_unreadCount);

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  int? _asInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    return int.tryParse('$value');
  }

  // Aperçu du dernier message dans la liste des discussions
  String _previewOf(Map last) {
    if (last['deleted_at'] != null) return 'Message supprimé';
    final body = '${last['body'] ?? ''}';
    if (body.startsWith('REEM_AUDIO:')) return '🎤 Message vocal';
    return body.startsWith('REEM_VIDEO:') ? '🎬 Vidéo' : body;
  }

  // ---------------------------------------------------------------------------
  // NOTIFICATIONS
  // ---------------------------------------------------------------------------

  Future<void> _openNotification(Map<String, dynamic> notification) async {
    final id = _asInt(notification['id']);
    if (id != null && notification['read_at'] == null) {
      setState(
        () => notification['read_at'] = DateTime.now().toIso8601String(),
      );
      _publishUnread();
      _inbox.markRead(id);
    }

    final type = '${notification['type']}';
    final dynamic rawData = notification['data'];
    final data = rawData is Map ? rawData : const {};
    final actor = notification['actor'];

    int? videoId = _asInt(data['video_id']);
    if (videoId == null && '${notification['subject_type']}' == 'video') {
      videoId = _asInt(notification['subject_id']);
    }

    Widget? page;
    if (type == 'comment' && videoId != null) {
      // Commentaire : la vidéo, avec la section commentaires ouverte sur ce commentaire
      page = VideoViewerScreen(
        videoId: videoId,
        openComments: true,
        highlightCommentId: _asInt(data['comment_id']),
      );
    } else if ((type == 'like' || type == 'favorite') && videoId != null) {
      // Like / favori : uniquement la vidéo
      page = VideoViewerScreen(videoId: videoId);
    } else if ((type == 'follow' || type == 'profile_view') && actor is Map) {
      final actorId = _asInt(actor['id']);
      if (actorId != null) page = ProfileScreen(userId: actorId);
    } else if (videoId != null) {
      page = VideoViewerScreen(videoId: videoId);
    } else if (actor is Map && _asInt(actor['id']) != null) {
      page = ChatScreen(
        otherUserId: _asInt(actor['id']),
        otherUserName: '${actor['name']}',
      );
    }

    if (page == null) return;
    final target = page;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => target));
    if (mounted) _loadData();
  }

  Future<bool> _setNotificationArchived(
    Map<String, dynamic> notification,
    bool archived,
  ) async {
    final id = _asInt(notification['id']);
    if (id == null) return false;
    final ok = await _inbox.setNotificationArchived(id, archived: archived);
    if (!ok)
      _toast(
        archived
            ? 'Archivage impossible. Réessaie.'
            : 'Restauration impossible. Réessaie.',
      );
    return ok;
  }

  Future<void> _deleteNotification(Map<String, dynamic> notification) async {
    final confirm = await _confirm(
      title: 'Supprimer cette notification ?',
      message: 'Cette action est définitive.',
      action: 'Supprimer',
    );
    if (confirm != true) return;
    final id = _asInt(notification['id']);
    if (id == null) return;
    final ok = await _inbox.deleteNotification(id);
    if (!mounted) return;
    if (!ok) {
      _toast('Suppression impossible. Réessaie.');
      return;
    }
    setState(() {
      _notifications.removeWhere((n) => n['id'] == notification['id']);
      _archivedNotifications.removeWhere((n) => n['id'] == notification['id']);
    });
    _publishUnread();
  }

  void _moveNotificationLocally(
    Map<String, dynamic> notification, {
    required bool toArchived,
  }) {
    setState(() {
      if (toArchived) {
        _notifications.removeWhere((n) => n['id'] == notification['id']);
        _archivedNotifications.insert(
          0,
          notification..['archived_at'] = DateTime.now().toIso8601String(),
        );
      } else {
        _archivedNotifications.removeWhere(
          (n) => n['id'] == notification['id'],
        );
        _notifications.insert(0, notification..['archived_at'] = null);
      }
    });
    _publishUnread();
  }

  Future<void> _markAllRead() async {
    if (_unreadCount == 0) return;
    final ok = await _inbox.markAllRead();
    if (!mounted) return;
    if (ok) {
      setState(() {
        for (final n in _notifications) {
          n['read_at'] ??= DateTime.now().toIso8601String();
        }
      });
      _publishUnread();
    }
  }

  Future<void> _clearNotifications() async {
    if (_notifications.isEmpty) return;
    final confirm = await _confirm(
      title: 'Tout effacer ?',
      message: 'Toutes tes notifications seront supprimées.',
      action: 'Tout effacer',
    );
    if (confirm != true) return;
    final ok = await _inbox.clearNotifications();
    if (!mounted) return;
    if (ok) {
      setState(() => _notifications = []);
      _publishUnread();
    } else {
      _toast('Suppression impossible. Réessaie.');
    }
  }

  // ---------------------------------------------------------------------------
  // DISCUSSIONS
  // ---------------------------------------------------------------------------

  Map<String, dynamic>? _otherParticipant(Map<String, dynamic> conversation) {
    final participants = (conversation['participants'] as List<dynamic>?) ?? [];
    final me = _session.currentUser?['id'];
    for (final p in participants) {
      if (p is Map && p['id'] != me) return Map<String, dynamic>.from(p);
    }
    return null;
  }

  void _openConversation(Map<String, dynamic> conversation) {
    final other = _otherParticipant(conversation);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          conversationId: _asInt(conversation['id']),
          otherUserName: other?['name']?.toString() ?? 'Discussion',
        ),
      ),
    ).then((_) => _loadData());
  }

  Future<bool> _deleteConversation(Map<String, dynamic> conversation) async {
    final confirm = await _confirm(
      title: 'Supprimer la discussion ?',
      message: 'Elle disparaît de ta liste. L’autre personne la garde.',
      action: 'Supprimer',
    );
    if (confirm != true) return false;
    final id = _asInt(conversation['id']);
    if (id == null) return false;
    final ok = await _inbox.deleteConversation(id);
    if (!ok) _toast('Suppression impossible. Réessaie.');
    return ok;
  }

  Future<bool> _setConversationArchived(
    Map<String, dynamic> conversation,
    bool archived,
  ) async {
    final id = _asInt(conversation['id']);
    if (id == null) return false;
    final ok = await _inbox.setConversationArchived(id, archived: archived);
    if (!ok)
      _toast(
        'Impossible de ${archived ? 'archiver' : 'restaurer'} la discussion.',
      );
    return ok;
  }

  void _moveConversationLocally(
    Map<String, dynamic> conversation, {
    required bool toArchived,
  }) {
    setState(() {
      if (toArchived) {
        _conversations.removeWhere((c) => c['id'] == conversation['id']);
        _archivedConversations.insert(0, conversation);
      } else {
        _archivedConversations.removeWhere(
          (c) => c['id'] == conversation['id'],
        );
        _conversations.insert(0, conversation);
      }
    });
  }

  /// Appui long sur une discussion (indispensable sur le web, où le glissement est peu pratique).
  Future<void> _showConversationMenu(
    Map<String, dynamic> conversation,
    String name,
  ) async {
    HapticFeedback.mediumImpact();
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: sheetContext.reem.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: sheetContext.reem.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: sheetContext.reem.text,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              ListTile(
                leading: Icon(
                  Icons.chat_bubble_outline_rounded,
                  color: sheetContext.reem.text,
                ),
                title: Text(
                  'Ouvrir',
                  style: TextStyle(color: sheetContext.reem.text),
                ),
                onTap: () => Navigator.pop(sheetContext, 'open'),
              ),
              ListTile(
                leading: Icon(
                  _showArchivedConversations
                      ? Icons.unarchive_outlined
                      : Icons.archive_outlined,
                  color: sheetContext.reem.text,
                ),
                title: Text(
                  _showArchivedConversations ? 'Restaurer' : 'Archiver',
                  style: TextStyle(color: sheetContext.reem.text),
                ),
                onTap: () => Navigator.pop(sheetContext, 'archive'),
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: ReemColors.like,
                ),
                title: const Text(
                  'Supprimer la discussion',
                  style: TextStyle(color: ReemColors.like),
                ),
                onTap: () => Navigator.pop(sheetContext, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'open') {
      _openConversation(conversation);
    } else if (action == 'archive') {
      final ok = await _setConversationArchived(
        conversation,
        !_showArchivedConversations,
      );
      if (ok && mounted) {
        _moveConversationLocally(
          conversation,
          toArchived: !_showArchivedConversations,
        );
      }
    } else if (action == 'delete') {
      final ok = await _deleteConversation(conversation);
      if (ok && mounted) {
        setState(() {
          _conversations.removeWhere((c) => c['id'] == conversation['id']);
          _archivedConversations.removeWhere(
            (c) => c['id'] == conversation['id'],
          );
        });
      }
    }
  }

  Future<bool?> _confirm({
    required String title,
    required String message,
    required String action,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(
          message,
          style: TextStyle(color: dialogContext.reem.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(
              'Annuler',
              style: TextStyle(color: dialogContext.reem.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(action, style: const TextStyle(color: ReemColors.like)),
          ),
        ],
      ),
    );
  }

  void _showNewMessageSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => _NewMessageSheet(
        inbox: _inbox,
        onUserChosen: (user) async {
          Navigator.pop(context);
          final conversation = await _inbox.startConversation(
            user['id'] as int,
          );
          if (!mounted) return;
          if (conversation == null) {
            _toast('Impossible de démarrer la discussion.');
            return;
          }
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ChatScreen(
                conversationId: _asInt(conversation['id']),
                otherUserName: user['name']?.toString() ?? 'Discussion',
              ),
            ),
          ).then((_) => _loadData());
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // INTERFACE
  // ---------------------------------------------------------------------------

  String _conversationStamp(dynamic value) {
    final date = DateLabels.parse(value);
    return date == null ? '' : DateLabels.conversationStamp(date);
  }

  String _notificationStamp(dynamic value) {
    final date = DateLabels.parse(value);
    return date == null ? '' : DateLabels.notificationStamp(date);
  }

  // ── Panneau latéral (PC) : même contenu, présenté comme TikTok web ──
  Widget _panelChip(String label, String value) {
    final on = _notifFilter == value;
    return GestureDetector(
      onTap: () => setState(() => _notifFilter = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: on ? context.reem.text : context.reem.surfaceHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: on ? context.reem.sidebar : context.reem.text,
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
          ),
        ),
      ),
    );
  }

  Widget _panelButton(IconData icon, String tip, VoidCallback? onTap) {
    return Tooltip(
      message: tip,
      child: Material(
        color: context.reem.surfaceHigh,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, color: context.reem.text, size: 19),
          ),
        ),
      ),
    );
  }

  Widget _buildPanel() {
    final isConv = widget.mode == MessagesMode.conversations;
    final signedIn = _session.isAuthenticated;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 14, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  isConv ? 'Messages' : 'Notifications',
                  style: TextStyle(
                    color: context.reem.text,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (signedIn && isConv) ...[
                _panelButton(
                  _showArchivedConversations
                      ? Icons.forum_outlined
                      : Icons.archive_outlined,
                  _showArchivedConversations
                      ? 'Discussions actives'
                      : 'Discussions archivées',
                  () => setState(
                    () => _showArchivedConversations =
                        !_showArchivedConversations,
                  ),
                ),
                const SizedBox(width: 8),
                _panelButton(
                  Icons.edit_square,
                  'Nouveau message',
                  _showNewMessageSheet,
                ),
                const SizedBox(width: 8),
              ],
              if (signedIn && !isConv) ...[
                _panelButton(
                  _showArchived
                      ? Icons.notifications_active_outlined
                      : Icons.archive_outlined,
                  _showArchived
                      ? 'Notifications actives'
                      : 'Notifications archivées',
                  () => setState(() => _showArchived = !_showArchived),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  tooltip: 'Plus',
                  color: context.reem.surfaceHigh,
                  offset: const Offset(0, 42),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  onSelected: (value) {
                    switch (value) {
                      case 'read':
                        _markAllRead();
                      case 'clear':
                        _clearNotifications();
                      case 'refresh':
                        _loadData(showSpinner: true);
                    }
                  },
                  itemBuilder: (_) => [
                    _menuItem(
                      'read',
                      Icons.done_all_rounded,
                      'Tout marquer comme lu',
                    ),
                    _menuItem(
                      'clear',
                      Icons.delete_sweep_rounded,
                      'Effacer les notifications',
                    ),
                    _menuItem('refresh', Icons.refresh_rounded, 'Actualiser'),
                  ],
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: context.reem.surfaceHigh,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.more_horiz_rounded,
                      color: context.reem.text,
                      size: 19,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (widget.onExpand != null) ...[
                _panelButton(
                  Icons.open_in_full_rounded,
                  'Agrandir',
                  widget.onExpand,
                ),
                const SizedBox(width: 8),
              ],
              _panelButton(Icons.close_rounded, 'Fermer', widget.onClose),
            ],
          ),
        ),
        if (!isConv && signedIn)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _panelChip('Toutes les activités', 'all'),
                _panelChip('J’aime', 'like'),
                _panelChip('Commentaires', 'comment'),
                _panelChip('Mentions et étiquettes', 'mention'),
                _panelChip('Followers', 'follow'),
              ],
            ),
          ),
        Expanded(
          child: !signedIn
              ? _buildGuest()
              : _isLoading
              ? const Center(child: CircularProgressIndicator())
              : (isConv ? _buildConversations() : _buildNotifications()),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mode != MessagesMode.both)
      return Material(color: Colors.transparent, child: _buildPanel());
    if (!_session.isAuthenticated) return _buildGuest();

    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 14, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Messages',
                        style: TextStyle(color: context.reem.text, fontSize: 26, fontWeight: FontWeight.w900),
                      ),
                    ],
                  ),
                ),
                _roundAction(
                  Icons.edit_square,
                  'Nouveau message',
                  _showNewMessageSheet,
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  tooltip: 'Plus',
                  color: context.reem.surfaceHigh,
                  offset: const Offset(0, 46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  onSelected: (value) {
                    switch (value) {
                      case 'read':
                        _markAllRead();
                      case 'clear':
                        _clearNotifications();
                      case 'refresh':
                        _loadData(showSpinner: true);
                    }
                  },
                  itemBuilder: (_) => [
                    _menuItem(
                      'read',
                      Icons.done_all_rounded,
                      'Tout marquer comme lu',
                    ),
                    _menuItem(
                      'clear',
                      Icons.delete_sweep_rounded,
                      'Effacer les notifications',
                    ),
                    _menuItem('refresh', Icons.refresh_rounded, 'Actualiser'),
                  ],
                  child: _roundIcon(Icons.more_horiz_rounded),
                ),
              ],
            ),
          ),
          _storyRow(),
          Container(
            height: 48,
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: context.reem.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: context.reem.border),
            ),
            child: TabBar(
              dividerColor: Colors.transparent,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                gradient: ReemColors.gradient,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: ReemColors.primary.withValues(alpha: 0.35),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              labelColor: Colors.white,
              unselectedLabelColor: context.reem.textMuted,
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
              splashBorderRadius: BorderRadius.circular(14),
              tabs: [
                const Tab(text: 'Discussions'),
                Tab(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('Notifications'),
                      if (_unreadCount > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: ReemColors.like,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            _unreadCount > 99 ? '99+' : '$_unreadCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    children: [_buildConversations(), _buildNotifications()],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _roundIcon(IconData icon) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: context.reem.surface,
        shape: BoxShape.circle,
        border: Border.all(color: context.reem.border),
      ),
      child: Icon(icon, color: context.reem.text, size: 21),
    );
  }

  Widget _roundAction(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(onTap: onTap, child: _roundIcon(icon)),
    );
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 19, color: context.reem.textSecondary),
          const SizedBox(width: 12),
          Text(label),
        ],
      ),
    );
  }

  Widget _buildGuest() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                gradient: ReemColors.gradient,
                borderRadius: BorderRadius.circular(26),
              ),
              child: const Icon(
                Icons.chat_bubble_rounded,
                color: Colors.white,
                size: 40,
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'Tes messages et notifications',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.reem.text,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Connecte-toi pour voir les likes, commentaires et nouveaux abonnés, et discuter avec les autres.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.reem.textSecondary,
                fontSize: 14,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const LoginScreen()),
              ),
              child: const Text('Se connecter'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? action,
  }) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: widget.bottomInset),
      children: [
        const SizedBox(height: 70),
        Center(
          child: Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  ReemColors.primary.withValues(alpha: 0.28),
                  Colors.transparent,
                ],
              ),
            ),
            child: Icon(icon, size: 46, color: ReemColors.primary),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: context.reem.text,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.reem.textMuted, height: 1.4),
          ),
        ),
        if (action != null) ...[
          const SizedBox(height: 20),
          Center(child: action),
        ],
      ],
    );
  }

  Widget _archiveBackground({required bool restoring}) {
    return Container(
      alignment: Alignment.centerRight,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      padding: const EdgeInsets.only(right: 24),
      decoration: BoxDecoration(
        color: ReemColors.primary,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (restoring)
            const Icon(Icons.unarchive_outlined, color: Colors.white, size: 22),
          if (restoring) const SizedBox(width: 8),
          Text(
            restoring ? 'Restaurer' : 'Archiver',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (!restoring) const SizedBox(width: 8),
          if (!restoring)
            const Icon(Icons.archive_outlined, color: Colors.white, size: 22),
        ],
      ),
    );
  }

  // ---- Discussions ----

  Widget _conversationFolders() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
    child: Row(
      children: [
        _filterChip(
          'Discussions',
          !_showArchivedConversations,
          () => setState(() => _showArchivedConversations = false),
        ),
        const SizedBox(width: 8),
        _filterChip(
          _archivedConversations.isEmpty
              ? 'Archivées'
              : 'Archivées · ${_archivedConversations.length}',
          _showArchivedConversations,
          () => setState(() => _showArchivedConversations = true),
        ),
      ],
    ),
  );

  Widget _buildConversations() {
    final q = _query.trim().toLowerCase();
    final folder = _showArchivedConversations
        ? _archivedConversations
        : _conversations;
    final visible = folder.where((c) {
      if (q.isEmpty) return true;
      final other = _otherParticipant(Map<String, dynamic>.from(c as Map));
      return (other?['name']?.toString().toLowerCase() ?? '').contains(q);
    }).toList();

    return RefreshIndicator(
      onRefresh: _loadData,
      child: folder.isEmpty
          ? Column(
              children: [
                _conversationFolders(),
                Expanded(
                  child: _emptyState(
                    icon: _showArchivedConversations
                        ? Icons.archive_outlined
                        : Icons.forum_rounded,
                    title: _showArchivedConversations
                        ? 'Aucune discussion archivée'
                        : 'Aucune discussion',
                    subtitle: _showArchivedConversations
                        ? 'Les discussions archivées apparaîtront ici.'
                        : 'Écris à quelqu’un pour commencer à discuter.',
                    action: _showArchivedConversations
                        ? null
                        : ElevatedButton.icon(
                            onPressed: _showNewMessageSheet,
                            icon: const Icon(Icons.edit_square, size: 18),
                            label: const Text('Nouveau message'),
                          ),
                  ),
                ),
              ],
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.only(bottom: widget.bottomInset + 8),
              itemCount: visible.length + 2,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return _conversationFolders();
                }
                if (index == 1) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                    child: TextField(
                      controller: _search,
                      onChanged: (v) {
                        _searchDebounce?.cancel();
                        _searchDebounce = Timer(
                          const Duration(milliseconds: 220),
                          () {
                            if (mounted) setState(() => _query = v);
                          },
                        );
                      },
                      style: TextStyle(
                        color: context.reem.text,
                        fontSize: 14.5,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Rechercher une discussion',
                        isDense: true,
                        filled: true,
                        fillColor: context.reem.surface,
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: context.reem.textMuted,
                          size: 21,
                        ),
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                icon: Icon(
                                  Icons.close_rounded,
                                  color: context.reem.textMuted,
                                  size: 19,
                                ),
                                onPressed: () {
                                  _search.clear();
                                  setState(() => _query = '');
                                },
                              ),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(26),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(26),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(26),
                          borderSide: const BorderSide(
                            color: ReemColors.primary,
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  );
                }
                final conversation = Map<String, dynamic>.from(
                  visible[index - 2] as Map,
                );
                final other = _otherParticipant(conversation);
                final messages =
                    (conversation['messages'] as List<dynamic>?) ?? [];
                final Map? last = messages.isNotEmpty
                    ? messages.first as Map
                    : null;
                final mine =
                    last != null &&
                    last['sender_id'] == _session.currentUser?['id'];
                final name = other?['name']?.toString() ?? 'Discussion';
                final unread = _asInt(conversation['unread_count']) ?? 0;
                final preview = last != null
                    ? '${mine ? 'Toi : ' : ''}${_previewOf(last)}'
                    : 'Aucun message';

                return Dismissible(
                  key: ValueKey('conv_${conversation['id']}'),
                  direction: DismissDirection.endToStart,
                  background: _archiveBackground(
                    restoring: _showArchivedConversations,
                  ),
                  confirmDismiss: (_) => _setConversationArchived(
                    conversation,
                    !_showArchivedConversations,
                  ),
                  onDismissed: (_) => _moveConversationLocally(
                    conversation,
                    toArchived: !_showArchivedConversations,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 3,
                    ),
                    child: Material(
                      color: unread > 0
                          ? ReemColors.primary.withValues(alpha: 0.12)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(22),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(22),
                        onTap: () => _openConversation(conversation),
                        onLongPress: () =>
                            _showConversationMenu(conversation, name),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(12, 11, 14, 11),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: unread > 0
                                  ? ReemColors.primary.withValues(alpha: 0.35)
                                  : Colors.transparent,
                            ),
                          ),
                          child: Row(
                            children: [
                              _RingAvatar(
                                url: other?['profile_photo_path']?.toString(),
                                name: name,
                                radius: 28,
                                ring: unread > 0,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: context.reem.text,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15.5,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      preview,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: unread > 0
                                            ? context.reem.text
                                            : context.reem.textMuted,
                                        fontWeight: unread > 0
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    _conversationStamp(
                                      last?['created_at'] ??
                                          conversation['updated_at'],
                                    ),
                                    style: TextStyle(
                                      color: unread > 0
                                          ? ReemColors.primary
                                          : context.reem.textMuted,
                                      fontSize: 11.5,
                                      fontWeight: unread > 0
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                    ),
                                  ),
                                  if (unread > 0) ...[
                                    const SizedBox(height: 6),
                                    Container(
                                      constraints: const BoxConstraints(
                                        minWidth: 20,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        gradient: ReemColors.gradient,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        unread > 99 ? '99+' : '$unread',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  // ---- Notifications ----

  IconData _typeIcon(String type) {
    switch (type) {
      case 'like':
        return Icons.favorite_rounded;
      case 'comment':
        return Icons.chat_bubble_rounded;
      case 'favorite':
        return Icons.bookmark_rounded;
      case 'follow':
        return Icons.person_add_alt_1_rounded;
      default:
        return Icons.notifications_rounded;
    }
  }

  Color _typeColor(String type) {
    switch (type) {
      case 'like':
        return ReemColors.like;
      case 'favorite':
        return ReemColors.gold;
      case 'comment':
        return ReemColors.primary;
      default:
        return ReemColors.accent;
    }
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          gradient: selected ? ReemColors.gradient : null,
          color: selected ? null : context.reem.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? Colors.transparent : context.reem.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : context.reem.textSecondary,
            fontWeight: FontWeight.w700,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  Widget _buildNotifications() {
    bool matches(dynamic n) {
      final t = '${n['type']}';
      switch (_notifFilter) {
        case 'like':
          return t == 'like' || t == 'favorite';
        case 'comment':
          return t == 'comment';
        case 'mention':
          return t.contains('mention') || t.contains('tag');
        case 'follow':
          return t == 'follow';
        default:
          return true;
      }
    }

    final activeSource = _showArchived
        ? _archivedNotifications
        : _notifications;
    var source = _onlyUnread && !_showArchived
        ? activeSource.where((n) => n['read_at'] == null).toList()
        : List<dynamic>.from(activeSource);
    if (_notifFilter != 'all') source = source.where(matches).toList();
    final entries = <Object>[
      if (widget.mode == MessagesMode.both) '__filters__',
    ];
    String? lastGroup;
    for (final item in source) {
      final date = DateLabels.parse(item['created_at']);
      final group = date == null
          ? 'Plus tôt'
          : DateLabels.notificationGroup(date);
      if (group != lastGroup) {
        entries.add(group);
        lastGroup = group;
      }
      entries.add(item);
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      child: activeSource.isEmpty
          ? _emptyState(
              icon: _showArchived
                  ? Icons.archive_outlined
                  : Icons.notifications_rounded,
              title: _showArchived
                  ? 'Aucune notification archivée'
                  : 'Aucune notification',
              subtitle: _showArchived
                  ? 'Les notifications archivées apparaîtront ici.'
                  : 'Les likes, commentaires et nouveaux abonnés apparaîtront ici.',
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(bottom: widget.bottomInset + 8),
              itemCount: entries.length + (source.isEmpty ? 1 : 0),
              itemBuilder: (context, index) {
                if (index >= entries.length) {
                  return Padding(
                    padding: const EdgeInsets.all(40),
                    child: Center(
                      child: Text(
                        _notifFilter != 'all'
                            ? 'Aucune notification de ce type'
                            : 'Tout est lu 🎉',
                        style: TextStyle(
                          color: context.reem.textMuted,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  );
                }
                final entry = entries[index];
                if (entry == '__filters__') {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _filterChip(
                          'Toutes',
                          !_onlyUnread && !_showArchived,
                          () => setState(() {
                            _onlyUnread = false;
                            _showArchived = false;
                          }),
                        ),
                        _filterChip(
                          _unreadCount > 0
                              ? 'Non lues · $_unreadCount'
                              : 'Non lues',
                          _onlyUnread,
                          () => setState(() {
                            _onlyUnread = true;
                            _showArchived = false;
                          }),
                        ),
                        _filterChip(
                          'Archivées · ${_archivedNotifications.length}',
                          _showArchived,
                          () => setState(() {
                            _showArchived = true;
                            _onlyUnread = false;
                          }),
                        ),
                      ],
                    ),
                  );
                }
                if (entry is String) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
                    child: Text(
                      entry,
                      style: TextStyle(
                        color: context.reem.textSecondary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      ),
                    ),
                  );
                }
                final notification = Map<String, dynamic>.from(entry as Map);
                final actor = notification['actor'] is Map
                    ? Map<String, dynamic>.from(notification['actor'] as Map)
                    : null;
                final type = '${notification['type']}';
                final unread = notification['read_at'] == null;
                final name = actor?['name']?.toString() ?? '?';

                return Dismissible(
                  key: ValueKey(
                    'notif_${_showArchived ? 'archived' : 'active'}_${notification['id']}',
                  ),
                  direction: DismissDirection.endToStart,
                  background: _archiveBackground(restoring: _showArchived),
                  confirmDismiss: (_) =>
                      _setNotificationArchived(notification, !_showArchived),
                  onDismissed: (_) {
                    _moveNotificationLocally(
                      notification,
                      toArchived: !_showArchived,
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 3,
                    ),
                    child: Material(
                      color: unread
                          ? ReemColors.primary.withValues(alpha: 0.10)
                          : context.reem.surface,
                      borderRadius: BorderRadius.circular(20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => _openNotification(notification),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: unread
                                  ? ReemColors.primary.withValues(alpha: 0.35)
                                  : context.reem.border,
                            ),
                          ),
                          child: Row(
                            children: [
                              Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  _Avatar(
                                    url: actor?['profile_photo_path']
                                        ?.toString(),
                                    name: name,
                                    radius: 24,
                                  ),
                                  Positioned(
                                    right: -4,
                                    bottom: -4,
                                    child: Container(
                                      padding: const EdgeInsets.all(4.5),
                                      decoration: BoxDecoration(
                                        color: _typeColor(type),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: context.reem.surface,
                                          width: 2,
                                        ),
                                      ),
                                      child: Icon(
                                        _typeIcon(type),
                                        color: Colors.white,
                                        size: 11,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      notification['message']?.toString() ?? '',
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: context.reem.text,
                                        fontWeight: unread
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        fontSize: 14.5,
                                        height: 1.3,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _notificationStamp(
                                        notification['created_at'],
                                      ),
                                      style: TextStyle(
                                        color: context.reem.textMuted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (unread) ...[
                                const SizedBox(width: 10),
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: const BoxDecoration(
                                    gradient: ReemColors.gradient,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                              PopupMenuButton<String>(
                                tooltip: 'Actions de notification',
                                icon: Icon(
                                  Icons.more_horiz_rounded,
                                  color: context.reem.textMuted,
                                  size: 21,
                                ),
                                color: context.reem.surfaceHigh,
                                onSelected: (action) async {
                                  if (action == 'delete') {
                                    await _deleteNotification(notification);
                                  } else {
                                    final archived = action == 'archive';
                                    final ok = await _setNotificationArchived(
                                      notification,
                                      archived,
                                    );
                                    if (ok && mounted) {
                                      _moveNotificationLocally(
                                        notification,
                                        toArchived: archived,
                                      );
                                    }
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: _showArchived
                                        ? 'restore'
                                        : 'archive',
                                    child: Row(
                                      children: [
                                        Icon(
                                          _showArchived
                                              ? Icons.unarchive_outlined
                                              : Icons.archive_outlined,
                                          size: 19,
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          _showArchived
                                              ? 'Restaurer'
                                              : 'Archiver',
                                        ),
                                      ],
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.delete_outline_rounded,
                                          color: ReemColors.like,
                                          size: 19,
                                        ),
                                        SizedBox(width: 10),
                                        Text('Supprimer'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// Avatar avec un anneau dégradé (violet → orange) quand il y a du nouveau.
class _RingAvatar extends StatelessWidget {
  const _RingAvatar({
    required this.url,
    required this.name,
    required this.radius,
    this.ring = false,
  });

  final String? url;
  final String name;
  final double radius;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final avatar = _Avatar(url: url, name: name, radius: radius);
    if (!ring) return avatar;
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: const BoxDecoration(
        gradient: ReemColors.gradient,
        shape: BoxShape.circle,
      ),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: context.reem.surface,
          shape: BoxShape.circle,
        ),
        child: avatar,
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.url, required this.name, required this.radius});

  final String? url;
  final String name;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final photo = absoluteMediaUrl(url);
    return CircleAvatar(
      radius: radius,
      backgroundColor: context.reem.surfaceHigh,
      backgroundImage: photo != null ? NetworkImage(photo) : null,
      child: photo == null
          ? Text(
              name.isNotEmpty ? name[0].toUpperCase() : '?',
              style: TextStyle(
                color: context.reem.text,
                fontWeight: FontWeight.w700,
                fontSize: radius * 0.8,
              ),
            )
          : null,
    );
  }
}

/// Recherche d'une personne (nom ou @nom d'utilisateur) pour lui écrire.
class _NewMessageSheet extends StatefulWidget {
  const _NewMessageSheet({required this.inbox, required this.onUserChosen});

  final InboxService inbox;
  final ValueChanged<Map<String, dynamic>> onUserChosen;

  @override
  State<_NewMessageSheet> createState() => _NewMessageSheetState();
}

class _NewMessageSheetState extends State<_NewMessageSheet> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  List<dynamic> _results = [];
  List<dynamic> _contacts = [];
  bool _loadingContacts = true;
  bool _searching = false;
  String _lastTerm = '';

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  Future<void> _loadContacts() async {
    final results = await Future.wait([
      widget.inbox.fetchFollowingUsers(),
      widget.inbox.fetchFriends(),
    ]);
    final merged = <int, Map<String, dynamic>>{};
    for (final row in [...?results[0], ...?results[1]]) {
      if (row is! Map) continue;
      final user = Map<String, dynamic>.from(row);
      final id = int.tryParse('${user['id']}');
      if (id != null) merged[id] = user;
    }
    if (!mounted) return;
    setState(() {
      _contacts = merged.values.toList()
        ..sort((a, b) => '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase()));
      if (_controller.text.trim().length < 2) _results = _contacts;
      _loadingContacts = false;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final term = value.trim();
    if (term.length < 2) {
      setState(() {
        _results = _contacts;
        _searching = false;
        _lastTerm = term;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final found = await widget.inbox.searchUsers(term);
      if (!mounted) return;
      setState(() {
        _results = found;
        _searching = false;
        _lastTerm = term;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.72;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: ReemColors.gradient,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.edit_square,
                      color: Colors.white,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Nouveau message',
                    style: TextStyle(
                      color: context.reem.text,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: TextField(
                controller: _controller,
                autofocus: true,
                onChanged: _onChanged,
                style: TextStyle(color: context.reem.text),
                decoration: InputDecoration(
                  hintText: 'Rechercher un nom ou @utilisateur',
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: context.reem.textMuted,
                  ),
                  fillColor: context.reem.surfaceHigh,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(
              child: (_searching || (_loadingContacts && _controller.text.trim().length < 2))
                  ? const Center(child: CircularProgressIndicator())
                  : _results.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.person_search_rounded,
                            size: 46,
                            color: context.reem.border,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _lastTerm.length >= 2
                                ? 'Personne trouvé(e)'
                                : 'Aucun abonnement pour le moment',
                            style: TextStyle(color: context.reem.textMuted),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                      itemCount: _results.length,
                      itemBuilder: (context, index) {
                        final user = Map<String, dynamic>.from(
                          _results[index] as Map,
                        );
                        final username = user['username']?.toString();
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Material(
                            color: context.reem.surfaceHigh,
                            borderRadius: BorderRadius.circular(18),
                            child: ListTile(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                              leading: _Avatar(
                                url: user['profile_photo_path']?.toString(),
                                name: user['name']?.toString() ?? '?',
                                radius: 22,
                              ),
                              title: Text(
                                '${user['name']}',
                                style: TextStyle(
                                  color: context.reem.text,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: username != null && username.isNotEmpty
                                  ? Text(
                                      '@$username',
                                      style: TextStyle(
                                        color: context.reem.textMuted,
                                      ),
                                    )
                                  : null,
                              trailing: Icon(
                                Icons.send_rounded,
                                color: ReemColors.primary.withValues(
                                  alpha: 0.9,
                                ),
                                size: 20,
                              ),
                              onTap: () => widget.onUserChosen(user),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
