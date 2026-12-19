import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../theme/reem_theme.dart';

/// Ce que la ligne de montage sait d'un clip (vidéo ou photo).
class TimelineClip {
  const TimelineClip({
    required this.id,
    required this.isImage,
    required this.sourceMs,
    required this.startMs,
    required this.endMs,
    required this.frames,
  });

  final int id;
  final bool isImage;
  final double sourceMs; // durée complète du fichier d'origine
  final double startMs; // début gardé
  final double endMs; // fin gardée
  final List<ImageProvider> frames; // images réparties sur TOUTE la durée d'origine

  double get lengthMs => endMs - startMs;
}

/// Ligne de montage large façon CapCut : chaque clip est une bande d'images dont la largeur
/// suit la durée. Le clip sélectionné a deux poignées : on les fait glisser pour ignorer le début
/// ou la fin. Toucher la bande déplace la tête de lecture.
class ClipTimeline extends StatefulWidget {
  const ClipTimeline({
    super.key,
    required this.clips,
    required this.selected,
    required this.playheadMs,
    required this.onSelect,
    required this.onTrim,
    required this.onTrimEnd,
    required this.onSeek,
    required this.onAdd,
    this.adding = false,
    this.minClipMs = 500,
    this.lane,
    this.showHandles = true,
  });

  final List<TimelineClip> clips;
  final int selected;
  final double playheadMs; // position dans le fichier d'origine du clip sélectionné
  final ValueChanged<int> onSelect;
  final void Function(int index, double startMs, double endMs) onTrim;
  final ValueChanged<int> onTrimEnd;
  final ValueChanged<double> onSeek;
  final VoidCallback onAdd;
  final bool adding;
  final double minClipMs;

  /// false : les poignées des vidéos sont retirées (le découpage se fait dans la barre TrimStrip)
  final bool showHandles;

  /// Piste placée sous les clips, à la même échelle (ex. la musique)
  final Widget? lane;

  static const double pps = 56; // pixels par seconde
  static const double stripHeight = 62;

  @override
  State<ClipTimeline> createState() => _ClipTimelineState();
}

class _ClipTimelineState extends State<ClipTimeline> {
  final Map<int, GlobalKey> _keys = {};

  @override
  void didUpdateWidget(covariant ClipTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = oldWidget.selected != widget.selected ||
        oldWidget.clips.length != widget.clips.length;
    if (changed && widget.selected >= 0 && widget.selected < widget.clips.length) {
      final key = _keys[widget.clips[widget.selected].id];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = key?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 220), alignment: 0.5);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lane = widget.lane;
    return SizedBox(
      height: ClipTimeline.stripHeight + 22 + (lane != null ? 50 : 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (var i = 0; i < widget.clips.length; i++) _block(i),
                const SizedBox(width: 4),
                _addButton(),
                const SizedBox(width: 30),
              ],
            ),
            // Piste musicale juste sous la ligne de la vidéo
            if (lane != null) ...[
              const SizedBox(height: 10),
              lane,
            ],
          ],
        ),
      ),
    );
  }

  Widget _addButton() {
    return GestureDetector(
      onTap: widget.adding ? null : widget.onAdd,
      child: Container(
        width: 46,
        height: ClipTimeline.stripHeight,
        decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(10)),
        child: widget.adding
            ? const Center(
                child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)),
              )
            : const Icon(Icons.add_rounded, color: Colors.white, size: 28),
      ),
    );
  }

  Widget _block(int index) {
    final clip = widget.clips[index];
    final selected = index == widget.selected;
    const pps = ClipTimeline.pps;
    final width = (clip.lengthMs / 1000 * pps).clamp(44.0, 100000.0).toDouble();
    final sourcePx = clip.sourceMs / 1000 * pps;
    final startPx = clip.startMs / 1000 * pps;
    final key = _keys.putIfAbsent(clip.id, () => GlobalKey());

    final playheadX = ((widget.playheadMs - clip.startMs) / 1000 * pps).clamp(0.0, width).toDouble();

    return RepaintBoundary(
      key: key,
      child: Padding(
      padding: const EdgeInsets.only(right: 3),
      child: SizedBox(
        width: width,
        height: ClipTimeline.stripHeight,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Bande d'images : on ne voit que la partie gardée
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) {
                  if (!selected) {
                    widget.onSelect(index);
                  } else {
                    widget.onSeek((clip.startMs + d.localPosition.dx / pps * 1000).clamp(clip.startMs, clip.endMs - 1).toDouble());
                  }
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(selected ? 4 : 9),
                  child: Stack(
                    children: [
                      Positioned(
                        left: -startPx,
                        top: 0,
                        bottom: 0,
                        width: sourcePx < width ? width : sourcePx,
                        child: _frames(clip),
                      ),
                      Positioned(
                        left: 5,
                        bottom: 3,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(clip.isImage ? Icons.image_rounded : Icons.videocam_rounded, color: Colors.white70, size: 10),
                              const SizedBox(width: 3),
                              Text(
                                '${(clip.lengthMs / 1000).toStringAsFixed(1)}s',
                                style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (selected) ...[
              // Cadre blanc
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white, width: 2.5),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
              ),
              // Poignée de gauche : ignorer le début
              if (widget.showHandles || clip.isImage)
              Positioned(
                left: -12,
                top: 0,
                bottom: 0,
                width: 30,
                child: _handle(
                  alignment: Alignment.centerRight,
                  onDrag: (dx) {
                    final start = (clip.startMs + dx / pps * 1000).clamp(0.0, clip.endMs - widget.minClipMs).toDouble();
                    widget.onTrim(index, start, clip.endMs);
                  },
                  onEnd: () => widget.onTrimEnd(index),
                ),
              ),
              // Poignée de droite : ignorer la fin
              if (widget.showHandles || clip.isImage)
              Positioned(
                right: -12,
                top: 0,
                bottom: 0,
                width: 30,
                child: _handle(
                  alignment: Alignment.centerLeft,
                  onDrag: (dx) {
                    final end = (clip.endMs + dx / pps * 1000).clamp(clip.startMs + widget.minClipMs, clip.sourceMs).toDouble();
                    widget.onTrim(index, clip.startMs, end);
                  },
                  onEnd: () => widget.onTrimEnd(index),
                ),
              ),
              // Tête de lecture
              Positioned(
                left: playheadX - 1,
                top: -8,
                bottom: -8,
                width: 2,
                child: const IgnorePointer(child: ColoredBox(color: Colors.white)),
              ),
              Positioned(
                left: playheadX - 4,
                top: -12,
                child: const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                    child: SizedBox(width: 8, height: 8),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ));
  }

  Widget _handle({
    required Alignment alignment,
    required void Function(double dx) onDrag,
    required VoidCallback onEnd,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      dragStartBehavior: DragStartBehavior.down, // réagit dès le premier pixel, sans attendre le seuil de glissement
      onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
      onHorizontalDragEnd: (_) => onEnd(),
      onHorizontalDragCancel: onEnd,
      child: Align(
        alignment: alignment,
        child: Container(
          width: 14,
          height: ClipTimeline.stripHeight,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.horizontal(
              left: Radius.circular(alignment == Alignment.centerRight ? 7 : 0),
              right: Radius.circular(alignment == Alignment.centerLeft ? 7 : 0),
            ),
          ),
          child: const Center(
            child: Icon(Icons.drag_indicator_rounded, size: 12, color: Color(0xFF3B2A7A)),
          ),
        ),
      ),
    );
  }

  Widget _frames(TimelineClip clip) {
    if (clip.frames.isEmpty) {
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [Color(0xFF2A1F5C), Color(0xFF3B2A7A)]),
        ),
        child: Icon(clip.isImage ? Icons.image_rounded : Icons.videocam_rounded, color: Colors.white24, size: 26),
      );
    }
    return Row(
      children: [
        for (final frame in clip.frames)
          Expanded(
            child: Image(
              image: frame,
              fit: BoxFit.cover,
              height: double.infinity,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF2A1F5C)),
            ),
          ),
      ],
    );
  }
}
