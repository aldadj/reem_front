import 'package:flutter/material.dart';

import '../screens/story_viewer_screen.dart';
import 'session_manager.dart';
import 'story_service.dart';

/// Qui a une story, partout dans l'app.
///  - `active[id] == true`  : story non vue → le cercle du profil est entouré et s'ouvre au toucher ;
///  - `active[id] == false` : story déjà vue → l'avatar se comporte comme s'il n'y avait pas de story
///    (on la revoit depuis le profil de la personne) ;
///  - absent : pas de story.
class StoryRegistry {
  StoryRegistry._();

  static final ValueNotifier<Map<int, bool>> active = ValueNotifier<Map<int, bool>>({});
  static DateTime? _lastRefresh;

  static int? get _myId => int.tryParse('${SessionManager().currentUser?['id']}');

  static bool hasUnseen(int userId) => userId != _myId && active.value[userId] == true;

  static bool hasAny(int userId) => active.value.containsKey(userId);

  static Future<void> refresh({bool force = true}) async {
    if (!SessionManager().isAuthenticated) return;
    final now = DateTime.now();
    if (!force && _lastRefresh != null && now.difference(_lastRefresh!) < const Duration(seconds: 20)) return;
    _lastRefresh = now;
    final result = await StoryService().fetchActive();
    active.value = result;
  }

  static void _markSeen(int userId) {
    if (!active.value.containsKey(userId)) return;
    active.value = {...active.value, userId: false};
  }

  /// Ouvre directement la story d'une personne.
  static Future<void> open(BuildContext context, int userId) async {
    final group = await StoryService().fetchUserGroup(userId);
    if (group == null || group.stories.isEmpty) {
      active.value = {...active.value}..remove(userId);
      return;
    }
    if (!context.mounted) return;

    // Dès l'ouverture, la story compte comme vue : le cercle disparaît pour la prochaine fois
    final service = StoryService();
    if (!group.isMe) {
      for (final story in group.stories) {
        if (!story.viewed) service.markViewed(story.id);
      }
      _markSeen(userId);
    }

    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => StoryViewerScreen(groups: [group], startGroup: 0)),
    );
  }
}
