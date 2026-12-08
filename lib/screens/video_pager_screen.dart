import 'package:flutter/material.dart';

import '../models/video.dart' as app_models;
import '../widgets/video_player_item.dart';

/// Lecteur plein écran ouvert depuis une grille de profil : on peut faire défiler
/// vers le haut / le bas pour passer aux vidéos suivantes de la grille.
class VideoPagerScreen extends StatefulWidget {
  const VideoPagerScreen({
    super.key,
    required this.videos,
    this.initialIndex = 0,
    this.profileUserId,
  });

  final List<app_models.Video> videos;
  final int initialIndex;

  /// Profil depuis lequel on arrive : glisser à gauche n'ouvre pas ce même profil.
  final int? profileUserId;

  @override
  State<VideoPagerScreen> createState() => _VideoPagerScreenState();
}

class _VideoPagerScreenState extends State<VideoPagerScreen> {
  late final PageController _controller;
  final ValueNotifier<bool> _visible = ValueNotifier<bool>(true);
  late final ValueNotifier<int> _index;

  @override
  void initState() {
    super.initState();
    final start = widget.initialIndex.clamp(0, widget.videos.length - 1);
    _controller = PageController(initialPage: start);
    _index = ValueNotifier<int>(start);
  }

  @override
  void dispose() {
    _controller.dispose();
    _visible.dispose();
    _index.dispose();
    super.dispose();
  }

  List<String> _nextUrls(int index) => [
        for (var i = index + 1; i < widget.videos.length && i <= index + 4; i++) widget.videos[i].videoUrl,
      ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: PageView.builder(
        controller: _controller,
        scrollDirection: Axis.vertical,
        itemCount: widget.videos.length,
        allowImplicitScrolling: true,
        onPageChanged: (i) => _index.value = i,
        itemBuilder: (context, i) {
          final video = widget.videos[i];
          return VideoPlayerItem(
            key: ValueKey('pager_${video.id}_$i'),
            video: video,
            feedVisible: _visible,
            visibleVideoIndex: _index,
            itemIndex: i,
            showBackButton: true,
            swipeLeftToProfile: video.authorId != 0 && video.authorId != widget.profileUserId,
            preloadUrls: _nextUrls(i),
            onPrevious: i > 0
                ? () => _controller.previousPage(duration: const Duration(milliseconds: 320), curve: Curves.easeOut)
                : null,
            onNext: i + 1 < widget.videos.length
                ? () => _controller.nextPage(duration: const Duration(milliseconds: 320), curve: Curves.easeOut)
                : null,
            onAutoNext: () {
              if (!_controller.hasClients || i + 1 >= widget.videos.length) return;
              _controller.nextPage(duration: const Duration(milliseconds: 320), curve: Curves.easeOut);
            },
          );
        },
      ),
    );
  }
}
