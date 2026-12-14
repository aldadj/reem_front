import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../services/story_service.dart';
import '../theme/reem_theme.dart';
import '../utils/date_labels.dart';
import '../utils/media_url.dart';

/// Lecteur de stories plein écran : une barre de progression par story,
/// toucher à droite = suivante, à gauche = précédente, maintenir = pause,
/// glisser vers le bas = fermer. Sur ses propres stories : vues et suppression.
class StoryViewerScreen extends StatefulWidget {
  const StoryViewerScreen({super.key, required this.groups, required this.startGroup});

  /// Liste partagée avec l'écran précédent (une suppression s'y reflète)
  final List<StoryGroup> groups;
  final int startGroup;

  @override
  State<StoryViewerScreen> createState() => _StoryViewerScreenState();
}

class _StoryViewerScreenState extends State<StoryViewerScreen> with SingleTickerProviderStateMixin {
  final StoryService _service = StoryService();
  late final AnimationController _progress;

  late int _groupIndex;
  int _storyIndex = 0;
  bool _paused = false;

  final TextEditingController _commentCtrl = TextEditingController();
  final FocusNode _commentFocus = FocusNode();
  bool _sending = false;
  bool _likeBusy = false;

  Player? _player;
  VideoController? _videoController;
  StreamSubscription<Duration>? _durationSub;

  StoryGroup get _group => widget.groups[_groupIndex];
  StoryItem get _story => _group.stories[_storyIndex];

  @override
  void initState() {
    super.initState();
    _groupIndex = widget.startGroup.clamp(0, widget.groups.length - 1);
    _storyIndex = _firstUnseen(_group);
    _progress = AnimationController(vsync: this)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _next();
      });
    _commentFocus.addListener(() {
      if (_commentFocus.hasFocus) {
        _pause();
      } else {
        _resume();
      }
    });
    _startStory();
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    _commentFocus.dispose();
    _progress.dispose();
    _disposePlayer();
    super.dispose();
  }

  int _firstUnseen(StoryGroup group) {
    final index = group.stories.indexWhere((story) => !story.viewed);
    return index < 0 ? 0 : index;
  }

  void _disposePlayer() {
    _durationSub?.cancel();
    _durationSub = null;
    _player?.dispose();
    _player = null;
    _videoController = null;
  }

  // ---------------------------------------------------------------------------
  // LECTURE
  // ---------------------------------------------------------------------------

  Future<void> _startStory() async {
    _disposePlayer();
    _progress.stop();
    _progress.value = 0;

    final story = _story;
    if (!_group.isMe && !story.viewed) {
      story.viewed = true;
      _service.markViewed(story.id);
    }
    if (mounted) setState(() {});

    if (story.isVideo) {
      final player = Player();
      _player = player;
      _videoController = VideoController(player);
      if (mounted) setState(() {});

      var started = false;
      void begin(Duration duration) {
        if (started || _player != player) return;
        started = true;
        _progress.duration = duration;
        if (!_paused) _progress.forward(from: 0);
      }

      _durationSub = player.stream.duration.listen((duration) {
        if (duration > Duration.zero) begin(duration);
      });
      await player.open(Media(story.mediaUrl), play: !_paused);

      // Si la durée n'est jamais annoncée, on avance quand même
      Future.delayed(const Duration(seconds: 4), () {
        if (mounted && !started) begin(const Duration(seconds: 15));
      });
    } else {
      _progress.duration = const Duration(seconds: 5);
      if (!_paused) _progress.forward(from: 0);
    }
  }

  void _next() {
    if (_storyIndex < _group.stories.length - 1) {
      setState(() => _storyIndex++);
      _startStory();
    } else if (_groupIndex < widget.groups.length - 1) {
      setState(() {
        _groupIndex++;
        _storyIndex = _firstUnseen(_group);
      });
      _startStory();
    } else {
      _close();
    }
  }

  void _previous() {
    if (_storyIndex > 0) {
      setState(() => _storyIndex--);
    } else if (_groupIndex > 0) {
      setState(() {
        _groupIndex--;
        _storyIndex = _group.stories.length - 1;
      });
    }
    _startStory();
  }

  void _pause() {
    _paused = true;
    _progress.stop();
    _player?.pause();
  }

  void _resume() {
    _paused = false;
    if (_progress.duration != null) _progress.forward();
    _player?.play();
  }

  void _close() {
    if (mounted) Navigator.of(context).pop(true);
  }

  // ---------------------------------------------------------------------------
  // ACTIONS SUR SES STORIES
  // ---------------------------------------------------------------------------

  Future<void> _deleteCurrent() async {
    _pause();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer cette story ?'),
        content: const Text('Elle disparaîtra pour tout le monde.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Annuler', style: TextStyle(color: context.reem.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Supprimer', style: TextStyle(color: ReemColors.like)),
          ),
        ],
      ),
    );
    if (confirm != true) {
      if (mounted) _resume();
      return;
    }

    final ok = await _service.delete(_story.id);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Suppression impossible. Réessaie.')),
      );
      _resume();
      return;
    }

    final group = _group;
    group.stories.removeAt(_storyIndex);
    if (group.stories.isEmpty) {
      widget.groups.removeAt(_groupIndex);
      if (widget.groups.isEmpty || _groupIndex >= widget.groups.length) {
        _close();
        return;
      }
      _storyIndex = 0;
    } else if (_storyIndex >= group.stories.length) {
      _storyIndex = group.stories.length - 1;
    }
    setState(() {});
    _startStory();
  }

  Future<void> _showViewers() async {
    _pause();
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => FutureBuilder<List<Map<String, dynamic>>>(
        future: _service.viewers(_story.id),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
          }
          final viewers = snapshot.data ?? [];
          if (viewers.isEmpty) {
            return SizedBox(
              height: 160,
              child: Center(
                child: Text('Personne n’a encore vu cette story.', style: TextStyle(color: context.reem.textMuted)),
              ),
            );
          }
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: viewers.length,
              itemBuilder: (context, index) {
                final user = Map<String, dynamic>.from(viewers[index]['user'] as Map);
                final photo = absoluteMediaUrl(user['profile_photo_path']?.toString());
                final name = '${user['name'] ?? ''}';
                final date = DateLabels.parse(viewers[index]['viewed_at']);
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: context.reem.surfaceHigh,
                    backgroundImage: photo != null ? NetworkImage(photo) : null,
                    child: photo == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : '?') : null,
                  ),
                  title: Text(name, style: TextStyle(color: context.reem.text, fontWeight: FontWeight.w600)),
                  subtitle: date == null
                      ? null
                      : Text(DateLabels.notificationStamp(date), style: TextStyle(color: context.reem.textMuted)),
                );
              },
            ),
          );
        },
      ),
    );
    if (mounted) _resume();
  }


  // ---------------------------------------------------------------------------
  // J'AIME ET COMMENTAIRES
  // ---------------------------------------------------------------------------

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
  }

  Future<void> _toggleLike() async {
    if (_likeBusy) return;
    _likeBusy = true;
    final story = _story;
    final wasLiked = story.liked;
    setState(() {
      story.liked = !wasLiked;
      story.likesCount = (story.likesCount + (wasLiked ? -1 : 1)).clamp(0, 1 << 30);
    });
    final result = await _service.toggleLike(story.id);
    _likeBusy = false;
    if (!mounted) return;
    if (result == null) {
      setState(() {
        story.liked = wasLiked;
        story.likesCount = (story.likesCount + (wasLiked ? 1 : -1)).clamp(0, 1 << 30);
      });
      _toast('Impossible d’aimer cette story. Réessaie.');
      return;
    }
    setState(() {
      story.liked = result['liked'] == true;
      story.likesCount = int.tryParse('${result['likes_count']}') ?? story.likesCount;
    });
  }

  Future<void> _sendComment() async {
    final text = _commentCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    final story = _story;
    setState(() => _sending = true);
    final created = await _service.addComment(story.id, text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (created == null) {
      final why = _service.lastCommentError;
      if (why != null) _commentCtrl.clear(); // commentaire refusé : on l'efface
      _toast(why ?? 'Commentaire non envoyé. Réessaie.');
      return;
    }
    _commentCtrl.clear();
    _commentFocus.unfocus();
    setState(() => story.commentsCount = int.tryParse('${created['comments_count']}') ?? story.commentsCount + 1);
    _toast('Commentaire envoyé');
  }

  Future<void> _showComments() async {
    _pause();
    final story = _story;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.reem.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheetContext) => _StoryCommentsSheet(
        service: _service,
        storyId: story.id,
        onCountChanged: (count) {
          if (mounted) setState(() => story.commentsCount = count);
        },
      ),
    );
    if (mounted) _resume();
  }

  Widget _socialButton({required IconData icon, required int count, required VoidCallback onTap, Color color = Colors.white}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 28, shadows: const [Shadow(color: Color(0x99000000), blurRadius: 6)]),
            Text('$count', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(StoryGroup group, StoryItem story) {
    final likeButton = _socialButton(
      icon: story.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      count: story.likesCount,
      color: story.liked ? ReemColors.like : Colors.white,
      onTap: _toggleLike,
    );
    final commentButton = _socialButton(
      icon: Icons.chat_bubble_outline_rounded,
      count: story.commentsCount,
      onTap: _showComments,
    );

    if (group.isMe) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
        child: Row(
          children: [
            TextButton.icon(
              onPressed: _showViewers,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              icon: const Icon(Icons.visibility_outlined, size: 20),
              label: Text('${story.viewsCount ?? 0} vue${(story.viewsCount ?? 0) > 1 ? 's' : ''}'),
            ),
            const Spacer(),
            likeButton,
            commentButton,
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 8, 10 + MediaQuery.viewInsetsOf(context).bottom),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _commentCtrl,
              focusNode: _commentFocus,
              maxLength: 300,
              maxLines: 1,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendComment(),
              style: const TextStyle(color: Colors.white),
              cursorColor: Colors.white,
              decoration: InputDecoration(
                counterText: '',
                isDense: true,
                hintText: 'Commenter cette story…',
                hintStyle: const TextStyle(color: Colors.white70),
                filled: true,
                fillColor: Colors.black38,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: const BorderSide(color: Colors.white54)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: const BorderSide(color: Colors.white54)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: const BorderSide(color: Colors.white)),
                suffixIcon: _sending
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                      )
                    : IconButton(
                        icon: const Icon(Icons.send_rounded, color: Colors.white),
                        onPressed: _sendComment,
                      ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          likeButton,
          commentButton,
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // INTERFACE
  // ---------------------------------------------------------------------------

  String _ago(DateTime? date) {
    if (date == null) return '';
    final diff = DateTime.now().difference(date);
    if (diff.inMinutes < 1) return 'à l’instant';
    if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
    return 'il y a ${diff.inHours} h';
  }

  String _remaining(DateTime? expires) {
    if (expires == null) return '';
    final left = expires.difference(DateTime.now());
    if (left.inMinutes <= 0) return 'Expire bientôt';
    if (left.inHours >= 1) return 'Disparaît dans ${left.inHours} h';
    return 'Disparaît dans ${left.inMinutes} min';
  }

  Widget _media() {
    final story = _story;
    if (story.isVideo) {
      final controller = _videoController;
      if (controller == null) return const Center(child: CircularProgressIndicator());
      return Video(controller: controller, controls: NoVideoControls, fit: BoxFit.contain);
    }
    return Image.network(
      story.mediaUrl,
      fit: BoxFit.contain,
      width: double.infinity,
      height: double.infinity,
      loadingBuilder: (context, child, loading) =>
          loading == null ? child : const Center(child: CircularProgressIndicator()),
      errorBuilder: (_, __, ___) => const Center(
        child: Text('Impossible d’afficher la story.', style: TextStyle(color: Colors.white70)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    final story = _story;
    final photo = absoluteMediaUrl(group.photo);
    const shadow = [Shadow(color: Color(0x99000000), blurRadius: 6)];

    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) > 700) _close();
        },
        onLongPressStart: (_) => _pause(),
        onLongPressEnd: (_) => _resume(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _media(),

            // Zones de toucher : gauche = précédente, droite = suivante
            Row(
              children: [
                Expanded(
                  flex: 1,
                  child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: _previous),
                ),
                Expanded(
                  flex: 2,
                  child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: _next),
                ),
              ],
            ),

            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: AnimatedBuilder(
                      animation: _progress,
                      builder: (context, _) => Row(
                        children: [
                          for (var i = 0; i < group.stories.length; i++)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(2),
                                  child: LinearProgressIndicator(
                                    value: i < _storyIndex ? 1 : (i == _storyIndex ? _progress.value : 0),
                                    minHeight: 2.5,
                                    backgroundColor: Colors.white30,
                                    valueColor: const AlwaysStoppedAnimation(Colors.white),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 4, 0),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 18,
                          backgroundColor: Colors.white24,
                          backgroundImage: photo != null ? NetworkImage(photo) : null,
                          child: photo == null
                              ? Text(group.name.isNotEmpty ? group.name[0].toUpperCase() : '?',
                                  style: const TextStyle(color: Colors.white))
                              : null,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                group.isMe ? 'Ta story' : group.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, shadows: shadow),
                              ),
                              Text(
                                group.isMe ? _remaining(story.expiresAt) : _ago(story.createdAt),
                                style: const TextStyle(color: Colors.white70, fontSize: 12, shadows: shadow),
                              ),
                            ],
                          ),
                        ),
                        if (group.isMe)
                          IconButton(
                            tooltip: 'Supprimer la story',
                            icon: const Icon(Icons.delete_outline_rounded, color: Colors.white, shadows: shadow),
                            onPressed: _deleteCurrent,
                          ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, color: Colors.white, shadows: shadow),
                          onPressed: _close,
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  if ((story.caption ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
                      child: Text(
                        story.caption!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600, height: 1.3, shadows: shadow),
                      ),
                    ),
                  _bottomBar(group, story),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// Fenêtre des commentaires d'une story.
class _StoryCommentsSheet extends StatefulWidget {
  const _StoryCommentsSheet({required this.service, required this.storyId, required this.onCountChanged});

  final StoryService service;
  final int storyId;
  final ValueChanged<int> onCountChanged;

  @override
  State<_StoryCommentsSheet> createState() => _StoryCommentsSheetState();
}

class _StoryCommentsSheetState extends State<_StoryCommentsSheet> {
  final TextEditingController _ctrl = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final items = await widget.service.comments(widget.storyId);
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
    widget.onCountChanged(items.length);
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final created = await widget.service.addComment(widget.storyId, text);
    if (!mounted) return;
    if (created == null) {
      setState(() => _sending = false);
      final why = widget.service.lastCommentError;
      if (why != null) _ctrl.clear(); // commentaire refusé : on l'efface
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why ?? 'Commentaire non envoyé. Réessaie.')));
      return;
    }
    _ctrl.clear();
    setState(() {
      _sending = false;
      _items = [..._items, created];
    });
    widget.onCountChanged(_items.length);
  }

  Future<void> _delete(Map<String, dynamic> item) async {
    final id = int.tryParse('${item['id']}');
    if (id == null) return;
    final ok = await widget.service.deleteComment(widget.storyId, id);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Suppression impossible.')));
      return;
    }
    setState(() => _items = _items.where((e) => e['id'] != item['id']).toList());
    widget.onCountChanged(_items.length);
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.7;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Text('Commentaires', style: TextStyle(color: context.reem.text, fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _items.isEmpty
                      ? Center(child: Text('Aucun commentaire. Sois le premier !', style: TextStyle(color: context.reem.textMuted)))
                      : ListView.builder(
                          itemCount: _items.length,
                          itemBuilder: (context, index) {
                            final item = _items[index];
                            final user = item['user'] is Map ? Map<String, dynamic>.from(item['user'] as Map) : <String, dynamic>{};
                            final photo = absoluteMediaUrl(user['profile_photo_path']?.toString());
                            final name = '${user['name'] ?? ''}';
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundColor: context.reem.surfaceHigh,
                                backgroundImage: photo != null ? NetworkImage(photo) : null,
                                child: photo == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : '?') : null,
                              ),
                              title: Text(name, style: TextStyle(color: context.reem.text, fontWeight: FontWeight.w700, fontSize: 13)),
                              subtitle: Text('${item['body'] ?? ''}', style: TextStyle(color: context.reem.text)),
                              trailing: item['can_delete'] == true
                                  ? IconButton(
                                      icon: Icon(Icons.delete_outline_rounded, color: context.reem.textMuted),
                                      onPressed: () => _delete(item),
                                    )
                                  : null,
                            );
                          },
                        ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        maxLength: 300,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: const InputDecoration(counterText: '', hintText: 'Ajouter un commentaire…', isDense: true),
                      ),
                    ),
                    IconButton(
                      icon: _sending
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.send_rounded, color: ReemColors.primary),
                      onPressed: _send,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
