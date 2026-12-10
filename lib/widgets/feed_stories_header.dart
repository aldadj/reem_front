import 'package:flutter/material.dart';

import '../services/live_service.dart';
import '../services/session_manager.dart';
import '../services/story_service.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';

/// Ligne de stories posée en haut des onglets « Suivis » et « Amis » (mobile).
///
///  - [mode] 0 : repliée (rien, ou deux mini-cercles en haut à gauche si [showMini])
///  - [mode] 1 : une ligne de stories (début du fil)
///  - [mode] 2 : grande ligne (quand on tire vers le bas, comme sur TikTok)
class FeedStoriesHeader extends StatelessWidget {
  const FeedStoriesHeader({
    super.key,
    required this.groups,
    required this.mine,
    required this.mode,
    required this.onOpen,
    required this.onOpenMine,
    required this.onAdd,
    required this.onExpand,
    required this.onCollapse,
    this.showMini = false,
    this.onLive,
  });

  final List<StoryGroup> groups; // les autres personnes (sans moi)
  final StoryGroup? mine;
  final int mode;
  final bool showMini;
  final ValueChanged<StoryGroup> onOpen;
  final VoidCallback onOpenMine;
  final VoidCallback onAdd;
  final VoidCallback onExpand;
  final VoidCallback onCollapse;
  final ValueChanged<LiveInfo>? onLive;

  @override
  Widget build(BuildContext context) {
    final big = mode == 2;
    final open = mode != 0;
    final diameter = big ? 66.0 : 52.0;
    final height = !open ? 0.0 : (big ? 118.0 : 90.0);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Ligne de stories
        AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          height: height,
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black.withOpacity(open ? 0.55 : 0), Colors.black.withOpacity(0)],
            ),
          ),
          child: IgnorePointer(
            ignoring: !open,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: open ? 1 : 0,
              child: OverflowBox(
                alignment: Alignment.topCenter,
                minHeight: 0,
                maxHeight: 130,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  // Un balayage vers le haut sur la ligne la range
                  onVerticalDragEnd: (d) {
                    if ((d.primaryVelocity ?? 0) < -150) onCollapse();
                  },
                  child: SizedBox(
                    height: 116,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                      children: [
                        _Tile(
                          name: 'Ta story',
                          photo: SessionManager().currentUser?['profile_photo_path']?.toString(),
                          initial: '${SessionManager().currentUser?['name'] ?? ''}',
                          diameter: diameter,
                          unseen: mine?.hasUnseen ?? false,
                          hasStory: mine != null,
                          isMine: true,
                          onTap: mine != null ? onOpenMine : onAdd,
                          onAdd: onAdd,
                        ),
                        for (final g in groups)
                          _Tile(
                            name: g.name,
                            photo: g.photo,
                            initial: g.name,
                            diameter: diameter,
                            unseen: g.hasUnseen,
                            hasStory: true,
                            live: LiveRegistry.of(g.userId) != null,
                            onTap: () {
                              final live = LiveRegistry.of(g.userId);
                              if (live != null && onLive != null) {
                                onLive!(live);
                              } else {
                                onOpen(g);
                              }
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),

        // Amis : quand la ligne est rangée, deux tout petits cercles en haut à gauche
        if (!open && showMini && groups.isNotEmpty)
          Positioned(
            left: 14,
            top: 4,
            child: GestureDetector(
              onTap: onExpand,
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                width: 26.0 + 16.0 * ((groups.length > 1 ? 2 : 1) - 1),
                height: 28,
                child: Stack(
                  children: [
                    for (var i = (groups.length > 1 ? 1 : 0); i >= 0; i--)
                      Positioned(
                        left: 16.0 * i,
                        child: _MiniRing(group: groups[i]),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

Widget _avatar(String? photo, String name, double radius) {
  final url = absoluteMediaUrl(photo);
  return CircleAvatar(
    radius: radius,
    backgroundColor: const Color(0xFF221838),
    backgroundImage: url != null ? NetworkImage(url) : null,
    child: url == null
        ? Text(
            name.isNotEmpty ? name[0].toUpperCase() : '?',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: radius * 0.8),
          )
        : null,
  );
}

class _MiniRing extends StatelessWidget {
  const _MiniRing({required this.group});

  final StoryGroup group;

  @override
  Widget build(BuildContext context) {
    final unseen = group.hasUnseen;
    return Container(
      width: 26,
      height: 26,
      padding: const EdgeInsets.all(1.6),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: unseen ? ReemColors.gradient : null,
        color: unseen ? null : Colors.white54,
        boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 4)],
      ),
      child: Container(
        padding: const EdgeInsets.all(1.2),
        decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black),
        child: ClipOval(
          child: SizedBox.expand(
            child: FittedBox(fit: BoxFit.cover, child: SizedBox(width: 40, height: 40, child: _avatar(group.photo, group.name, 20))),
          ),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.name,
    required this.photo,
    required this.initial,
    required this.diameter,
    required this.unseen,
    required this.hasStory,
    required this.onTap,
    this.isMine = false,
    this.live = false,
    this.onAdd,
  });

  final String name;
  final String? photo;
  final String initial;
  final double diameter;
  final bool unseen;
  final bool hasStory;
  final bool isMine;
  final bool live;
  final VoidCallback onTap;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final ringed = live || (hasStory && unseen);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 74,
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  width: diameter,
                  height: diameter,
                  padding: const EdgeInsets.all(2.6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: live
                        ? const LinearGradient(colors: [ReemColors.like, Color(0xFFFF6A3D)])
                        : (ringed ? ReemColors.gradient : null),
                    color: ringed ? null : (hasStory ? Colors.white38 : Colors.transparent),
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black),
                    child: ClipOval(
                      child: SizedBox.expand(
                        child: FittedBox(fit: BoxFit.cover, child: SizedBox(width: 60, height: 60, child: _avatar(photo, initial, 30))),
                      ),
                    ),
                  ),
                ),
                if (isMine && !hasStory)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: GestureDetector(
                      onTap: onAdd,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: ReemColors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.black, width: 2),
                        ),
                        child: const Icon(Icons.add_rounded, color: Colors.white, size: 15),
                      ),
                    ),
                  ),
                if (live)
                  Positioned(
                    bottom: -5,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: ReemColors.like,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.black, width: 1.5),
                      ),
                      child: const Text('LIVE', style: TextStyle(color: Colors.white, fontSize: 8.5, fontWeight: FontWeight.w900)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: hasStory && !unseen && !live ? Colors.white70 : Colors.white,
                fontSize: 11.5,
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
