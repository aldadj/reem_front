import 'dart:convert';

import 'package:flutter/material.dart';
import 'story_ring.dart';
import 'package:http/http.dart' as http;

import '../screens/auth_screen.dart';
import '../services/auth_service.dart';
import 'voice_bubble.dart';
import 'voice_comment_button.dart';
import '../services/session_manager.dart';

/// Commentaires d'une vidéo : réponses (un niveau), likes et suppression.
///
/// API attendue :
///  - GET    /videos/{id}/comments   -> liste (avec `replies` imbriquées OU `parent_id`)
///  - POST   /videos/{id}/comments   -> {comment, parent_id?}  (201)
///  - POST   /comments/{id}/like     -> {liked, likes_count}
///  - DELETE /comments/{id}          -> 200
class VideoCommentsPanel extends StatefulWidget {
  const VideoCommentsPanel({
    super.key,
    required this.videoId,
    required this.onClose,
    required this.onCountChanged,
    this.highlightCommentId,
    this.videoOwnerId,
  });

  /// Commentaire à faire défiler et surligner à l'ouverture (depuis une notification)
  final int? highlightCommentId;

  /// Auteur de la vidéo : il peut supprimer tous les commentaires de sa vidéo
  final Object? videoOwnerId;

  final int videoId;
  final VoidCallback onClose;
  final ValueChanged<int> onCountChanged;

  @override
  State<VideoCommentsPanel> createState() => _VideoCommentsPanelState();
}

class _VideoCommentsPanelState extends State<VideoCommentsPanel> {
  final SessionManager _sessionManager = SessionManager();
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();

  List<Map<String, dynamic>> _comments = []; // commentaires principaux
  final Map<int, List<Map<String, dynamic>>> _replies = {}; // parent -> réponses
  final Set<int> _expanded = {}; // commentaires dont les réponses sont ouvertes
  final Map<int, GlobalKey> _keys = {};
  int? _highlightId;

  bool _isLoading = true;
  bool _isSending = false;

  Map<String, dynamic>? _replyTo; // commentaire auquel on répond
  int? _replyRootId; // commentaire principal auquel la réponse s'accroche

  int get _total =>
      _comments.length + _replies.values.fold<int>(0, (sum, list) => sum + list.length);

  Map<String, String> _headers({bool json = false}) => {
        'Accept': 'application/json',
        if (json) 'Content-Type': 'application/json',
        if (_sessionManager.isAuthenticated)
          'Authorization': 'Bearer ${_sessionManager.authToken}',
      };

  int? _asInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    return int.tryParse('$value');
  }

  @override
  void initState() {
    super.initState();
    _loadComments();
  }


  @override
  void dispose() {
    _commentController.dispose();
    _inputFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // CHARGEMENT
  // ---------------------------------------------------------------------------

  Future<void> _loadComments() async {
    try {
      final response = await http.get(
        Uri.parse('${AuthService.baseUrl}/videos/${widget.videoId}/comments'),
        headers: _headers(),
      );
      if (response.statusCode != 200) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final decoded = jsonDecode(response.body);
      final List raw = decoded is List
          ? decoded
          : ((decoded is Map ? (decoded['data'] ?? decoded['comments']) : null) as List? ?? []);

      // On met tout à plat (réponses imbriquées ou non) puis on regroupe par parent_id
      final all = <Map<String, dynamic>>[];
      void collect(dynamic item, {int? parentId}) {
        if (item is! Map) return;
        final map = Map<String, dynamic>.from(item);
        final nested = map.remove('replies');
        map['parent_id'] = _asInt(map['parent_id']) ?? parentId;
        all.add(map);
        if (nested is List) {
          for (final reply in nested) {
            collect(reply, parentId: _asInt(map['id']));
          }
        }
      }

      for (final item in raw) {
        collect(item);
      }

      final top = <Map<String, dynamic>>[];
      final replies = <int, List<Map<String, dynamic>>>{};
      for (final comment in all) {
        final parent = _asInt(comment['parent_id']);
        if (parent == null) {
          top.add(comment);
        } else {
          (replies[parent] ??= []).add(comment);
        }
      }
      for (final list in replies.values) {
        list.sort((a, b) => '${a['created_at']}'.compareTo('${b['created_at']}'));
      }

      if (!mounted) return;
      setState(() {
        _comments = top;
        _replies
          ..clear()
          ..addAll(replies);
        _isLoading = false;
      });
      widget.onCountChanged(_total);
      _revealHighlight();
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // Fait défiler jusqu'au commentaire visé et le surligne quelques secondes
  void _revealHighlight() {
    final target = widget.highlightCommentId;
    if (target == null) return;

    int? rootId;
    if (_comments.any((c) => _asInt(c['id']) == target)) {
      rootId = target;
    } else {
      for (final entry in _replies.entries) {
        if (entry.value.any((r) => _asInt(r['id']) == target)) {
          rootId = entry.key;
          break;
        }
      }
    }
    if (rootId == null) return;

    final root = rootId;
    setState(() {
      _highlightId = target;
      if (root != target) _expanded.add(root);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[target]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 450),
          alignment: 0.25,
          curve: Curves.easeOutCubic,
        );
      }
    });
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _highlightId = null);
    });
  }

  // ---------------------------------------------------------------------------
  // ACTIONS
  // ---------------------------------------------------------------------------

  void _goToAuth() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const AuthScreen()));
  }

  void _startReply(Map<String, dynamic> comment, int rootId) {
    final name = (comment['user'] as Map?)?['name']?.toString() ?? '';
    setState(() {
      _replyTo = comment;
      _replyRootId = rootId;
      _expanded.add(rootId);
    });
    // Réponse à une réponse : on mentionne la personne
    final isReplyToReply = _asInt(comment['id']) != rootId;
    _commentController.text = isReplyToReply && name.isNotEmpty ? '@$name ' : '';
    _commentController.selection =
        TextSelection.collapsed(offset: _commentController.text.length);
    _inputFocus.requestFocus();
  }

  void _cancelReply() {
    setState(() {
      _replyTo = null;
      _replyRootId = null;
    });
    _commentController.clear();
  }

  /// Texte, ou lecteur audio pour un commentaire vocal.
  Widget _commentBody(String body) {
    if (body.startsWith('REEM_AUDIO:')) {
      try {
        final d = jsonDecode(body.substring(11)) as Map<String, dynamic>;
        return VoiceBubble(url: '${d['audio_url']}', seconds: int.tryParse('${d['duration_seconds']}') ?? 0, fromMe: false);
      } catch (_) {
        return const Text('🎤 Message vocal', style: TextStyle(color: Colors.white, fontSize: 14));
      }
    }
    return Text(body, style: const TextStyle(color: Colors.white, fontSize: 14));
  }

  Future<void> _sendComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty || _isSending) return;
    if (!_sessionManager.isAuthenticated) {
      _goToAuth();
      return;
    }

    final rootId = _replyRootId;
    setState(() => _isSending = true);
    try {
      final response = await http.post(
        Uri.parse('${AuthService.baseUrl}/videos/${widget.videoId}/comments'),
        headers: _headers(json: true),
        body: jsonEncode({
          'comment': text,
          if (rootId != null) 'parent_id': rootId,
        }),
      );

      if (response.statusCode == 201 || response.statusCode == 200) {
        final created = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
        created['likes_count'] ??= 0;
        created['liked_by_user'] ??= false;
        created['parent_id'] = rootId;
        created['user'] ??= {
          'id': _sessionManager.currentUser?['id'],
          'name': _sessionManager.currentUser?['name'] ?? 'Moi',
        };

        if (!mounted) return;
        setState(() {
          if (rootId != null) {
            (_replies[rootId] ??= []).add(created);
            _expanded.add(rootId);
          } else {
            _comments.insert(0, created);
          }
          _commentController.clear();
          _replyTo = null;
          _replyRootId = null;
        });
        widget.onCountChanged(_total);
      } else if (mounted) {
        String msg = 'Impossible d’envoyer le commentaire.';
        if (response.statusCode == 422) {
          // refusé par le filtre (insulte, spam, lien…) : le commentaire est supprimé
          try {
            msg = (jsonDecode(response.body) as Map)['message']?.toString() ?? msg;
          } catch (_) {}
          _commentController.clear();
        }
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Impossible d’envoyer le commentaire.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  // L'auteur du commentaire ou le propriétaire de la vidéo peuvent supprimer
  bool _canDelete(Map<String, dynamic> comment) {
    final me = _sessionManager.currentUser?['id'];
    if (me == null) return false;
    final authorId = (comment['user'] as Map?)?['id'] ?? comment['user_id'];
    final owner = widget.videoOwnerId;
    return '$authorId' == '$me' || (owner != null && '$owner' == '$me');
  }

  Future<void> _deleteComment(Map<String, dynamic> comment, int rootId) async {
    final id = _asInt(comment['id']);
    if (id == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer ce commentaire ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Supprimer', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      final r = await http.delete(
        Uri.parse('${AuthService.baseUrl}/comments/$id'),
        headers: _headers(),
      );
      if (r.statusCode != 200 && r.statusCode != 204) throw Exception();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Impossible de supprimer ce commentaire.')),
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      if (id == rootId) {
        _comments.removeWhere((c) => _asInt(c['id']) == id);
        _replies.remove(id);
      } else {
        _replies[rootId]?.removeWhere((c) => _asInt(c['id']) == id);
      }
    });
    widget.onCountChanged(_total);
  }

  Future<void> _toggleCommentLike(Map<String, dynamic> comment) async {
    if (!_sessionManager.isAuthenticated) {
      _goToAuth();
      return;
    }
    final id = _asInt(comment['id']);
    if (id == null) return;

    final wasLiked = comment['liked_by_user'] == true;
    final count = (comment['likes_count'] as num?)?.toInt() ?? 0;

    void apply(bool liked, int likes) {
      comment['liked_by_user'] = liked;
      comment['likes_count'] = likes < 0 ? 0 : likes;
    }

    setState(() => apply(!wasLiked, wasLiked ? count - 1 : count + 1));

    var success = false;
    try {
      final response = await http.post(
        Uri.parse('${AuthService.baseUrl}/comments/$id/like'),
        headers: _headers(),
      );
      success = response.statusCode == 200;
      if (success) {
        final data = jsonDecode(response.body);
        if (mounted && data is Map) {
          setState(() {
            if (data['liked'] != null) comment['liked_by_user'] = data['liked'] == true;
            if (data['likes_count'] is num) {
              comment['likes_count'] = (data['likes_count'] as num).toInt();
            }
          });
        }
      }
    } catch (_) {}

    if (!success && mounted) {
      setState(() => apply(wasLiked, count));
    }
  }

  // ---------------------------------------------------------------------------
  // INTERFACE
  // ---------------------------------------------------------------------------

  String _timeAgo(String? value) {
    if (value == null) return '';
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return '';
    final elapsed = DateTime.now().difference(date);
    if (elapsed.inDays > 0) return 'Il y a ${elapsed.inDays} j';
    if (elapsed.inHours > 0) return 'Il y a ${elapsed.inHours} h';
    if (elapsed.inMinutes > 0) return 'Il y a ${elapsed.inMinutes} min';
    return 'À l’instant';
  }

  Widget _buildCommentTile(
    Map<String, dynamic> comment, {
    required bool isReply,
    required int rootId,
  }) {
    final user = comment['user'] as Map? ?? {};
    final name = user['name']?.toString() ?? 'Utilisateur';
    final liked = comment['liked_by_user'] == true;
    final likes = (comment['likes_count'] as num?)?.toInt() ?? 0;
    final commentId = _asInt(comment['id']);
    final highlighted = commentId != null && commentId == _highlightId;

    return AnimatedContainer(
      key: commentId != null ? _keys.putIfAbsent(commentId, () => GlobalKey()) : null,
      duration: const Duration(milliseconds: 400),
      color: highlighted ? Colors.white.withValues(alpha: 0.14) : Colors.transparent,
      child: Padding(
        padding: EdgeInsets.fromLTRB(isReply ? 56 : 16, 8, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StoryRing(
              userId: _asInt(user['id']),
              child: CircleAvatar(
                radius: isReply ? 13 : 18,
                backgroundColor: Colors.white12,
                child: Text(
                  name.isNotEmpty ? name[0].toUpperCase() : '?',
                  style: TextStyle(color: Colors.white, fontSize: isReply ? 11 : 14),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _timeAgo(comment['created_at']?.toString()),
                        style: const TextStyle(color: Colors.white38, fontSize: 11),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _commentBody(comment['comment']?.toString() ?? ''),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () => _startReply(comment, rootId),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            'Répondre',
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      if (_canDelete(comment)) ...[
                        const SizedBox(width: 16),
                        GestureDetector(
                          onTap: () => _deleteComment(comment, rootId),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              'Supprimer',
                              style: TextStyle(
                                color: Colors.redAccent,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            Column(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: liked ? 'Je n’aime plus' : 'J’aime',
                  icon: Icon(
                    liked ? Icons.favorite : Icons.favorite_border,
                    color: liked ? Colors.redAccent : Colors.white54,
                    size: 20,
                  ),
                  onPressed: () => _toggleCommentLike(comment),
                ),
                Text(
                  likes > 0 ? '$likes' : '',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildRows() {
    final rows = <Widget>[];
    for (final comment in _comments) {
      final id = _asInt(comment['id']);
      if (id == null) continue;

      rows.add(_buildCommentTile(comment, isReply: false, rootId: id));

      final replies = _replies[id] ?? const <Map<String, dynamic>>[];
      if (replies.isNotEmpty) {
        final open = _expanded.contains(id);
        rows.add(
          Padding(
            padding: const EdgeInsets.only(left: 64, bottom: 4),
            child: GestureDetector(
              onTap: () => setState(() {
                open ? _expanded.remove(id) : _expanded.add(id);
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  open
                      ? 'Masquer les réponses'
                      : 'Voir ${replies.length} réponse${replies.length > 1 ? 's' : ''}',
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        );
        if (open) {
          for (final reply in replies) {
            rows.add(_buildCommentTile(reply, isReply: true, rootId: id));
          }
        }
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final replyName = (_replyTo?['user'] as Map?)?['name']?.toString();
    final isMobile = MediaQuery.sizeOf(context).width < 768;

    return Material(
      color: const Color(0xFF16121F),
      shape: RoundedRectangleBorder(
        borderRadius: isMobile
            ? const BorderRadius.vertical(top: Radius.circular(26))
            : BorderRadius.zero,
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // Poignée + en-tête
            if (isMobile)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 10, 10),
              child: Row(
                children: [
                  ShaderMask(
                    shaderCallback: (rect) => const LinearGradient(
                      colors: [Color(0xFF8F55FF), Color(0xFFFF8A2B)],
                    ).createShader(rect),
                    child: const Icon(Icons.chat_bubble_rounded, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _total == 0
                          ? 'Commentaires'
                          : '$_total commentaire${_total > 1 ? 's' : ''}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  InkResponse(
                    onTap: widget.onClose,
                    radius: 22,
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                        color: Colors.white10,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 24),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white10),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _comments.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: const [
                              Icon(Icons.forum_outlined, color: Colors.white24, size: 44),
                              SizedBox(height: 10),
                              Text(
                                'Pas encore de commentaire',
                                style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w700),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Lance la conversation !',
                                style: TextStyle(color: Colors.white38, fontSize: 12.5),
                              ),
                            ],
                          ),
                        )
                      : SingleChildScrollView(
                          controller: _scrollController,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: _buildRows(),
                          ),
                        ),
            ),
            if (_replyTo != null)
              Container(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
                child: Row(
                  children: [
                    const Icon(Icons.reply_rounded, color: Color(0xFF8F55FF), size: 16),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Réponse à ${replyName ?? 'ce commentaire'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Annuler la réponse',
                      onPressed: _cancelReply,
                      icon: const Icon(Icons.close, color: Colors.white54, size: 18),
                    ),
                  ],
                ),
              ),
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Colors.white10)),
              ),
              padding: const EdgeInsets.fromLTRB(12, 8, 10, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _commentController,
                      focusNode: _inputFocus,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: _replyTo != null
                            ? 'Écrire une réponse...'
                            : 'Ajouter un commentaire...',
                        hintStyle: const TextStyle(color: Colors.white38),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.08),
                        isDense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: (_) => _sendComment(),
                    ),
                  ),
                  const SizedBox(width: 6),
                  VoiceCommentButton(
                    videoId: widget.videoId,
                    parentId: _replyRootId,
                    // Recharge la liste pour afficher le vocal à sa place
                    onSent: (_, __) => _loadComments(),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _isSending ? null : _sendComment,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF8F55FF), Color(0xFFFF8A2B)],
                        ),
                      ),
                      child: _isSending
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 24),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
