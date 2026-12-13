import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../theme/reem_theme.dart';
import 'clip_timeline.dart';

/// Piste musicale posée sous la ligne de montage de la vidéo, à la même échelle (même largeur par seconde).
/// - Glisser la piste : choisir QUEL passage de la chanson accompagne la vidéo.
/// - Glisser la poignée de droite : raccourcir ou allonger le passage (il se répète s'il est plus court que la vidéo).
class MusicLane extends StatelessWidget {
  const MusicLane({
    super.key,
    required this.title,
    required this.songMs,
    required this.startMs,
    required this.endMs,
    required this.videoMs,
    required this.wave,
    required this.onChange,
    required this.onChangeEnd,
  });

  final String title;
  final double songMs; // durée totale de la chanson
  final double startMs; // début du passage dans la chanson
  final double endMs; // fin du passage
  final double videoMs; // durée totale de la vidéo montée
  final List<double> wave; // forme d'onde de toute la chanson (0..1), peut être vide
  final void Function(double startMs, double endMs) onChange;
  final VoidCallback onChangeEnd;

  static const double height = 38;
  static const double _minMs = 1000;

  @override
  Widget build(BuildContext context) {
    const pps = ClipTimeline.pps;
    final lengthMs = (endMs - startMs).clamp(_minMs, songMs).toDouble();
    final shownMs = math.min(lengthMs, math.max(videoMs, _minMs));
    final width = math.max(70.0, shownMs / 1000 * pps);

    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragUpdate: (d) {
                // le contenu suit le doigt : glisser vers la droite = un passage plus tôt dans la chanson
                final deltaMs = -d.delta.dx / pps * 1000;
                final len = endMs - startMs;
                final s = (startMs + deltaMs).clamp(0.0, math.max(0.0, songMs - len)).toDouble();
                onChange(s, s + len);
              },
              onHorizontalDragEnd: (_) => onChangeEnd(),
              onHorizontalDragCancel: onChangeEnd,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [ReemColors.primary.withValues(alpha: 0.55), ReemColors.accent.withValues(alpha: 0.45)],
                    ),
                    border: Border.all(color: Colors.white54, width: 1.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: CustomPaint(
                    painter: _LanePainter(wave: wave, songMs: songMs, startMs: startMs, widthPx: width),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8, right: 22),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.music_note_rounded, color: Colors.white, size: 13),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  shadows: [Shadow(color: Colors.black87, blurRadius: 3)],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Poignée de gauche : début du passage dans la chanson
          Positioned(
            left: -10,
            top: 0,
            bottom: 0,
            width: 28,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragUpdate: (d) {
                final s = (startMs + d.delta.dx / pps * 1000).clamp(0.0, endMs - _minMs).toDouble();
                onChange(s, endMs);
              },
              onHorizontalDragEnd: (_) => onChangeEnd(),
              onHorizontalDragCancel: onChangeEnd,
              child: Align(
                alignment: Alignment.centerRight,
                child: Container(
                  width: 14,
                  height: height,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.horizontal(left: Radius.circular(7)),
                  ),
                  child: const Center(child: Icon(Icons.drag_indicator_rounded, size: 12, color: Color(0xFF3B2A7A))),
                ),
              ),
            ),
          ),
          // Poignée de droite : durée du passage
          Positioned(
            right: -10,
            top: 0,
            bottom: 0,
            width: 28,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragUpdate: (d) {
                final limit = math.min(songMs, startMs + math.max(videoMs, _minMs));
                final e = (endMs + d.delta.dx / pps * 1000).clamp(startMs + _minMs, limit).toDouble();
                onChange(startMs, e);
              },
              onHorizontalDragEnd: (_) => onChangeEnd(),
              onHorizontalDragCancel: onChangeEnd,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: 14,
                  height: height,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.horizontal(right: Radius.circular(7)),
                  ),
                  child: const Center(child: Icon(Icons.drag_indicator_rounded, size: 12, color: Color(0xFF3B2A7A))),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LanePainter extends CustomPainter {
  const _LanePainter({required this.wave, required this.songMs, required this.startMs, required this.widthPx});

  final List<double> wave;
  final double songMs;
  final double startMs;
  final double widthPx;

  double _level(double ms) {
    if (wave.isEmpty || songMs <= 0) return 0.55;
    final pos = (ms / songMs).clamp(0.0, 1.0) * (wave.length - 1);
    final i = pos.floor();
    final j = math.min(wave.length - 1, i + 1);
    final f = pos - i;
    return wave[i] * (1 - f) + wave[j] * f;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const pps = ClipTimeline.pps;
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.78);
    final mid = size.height / 2;
    for (double x = 3; x < size.width - 3; x += 4) {
      final ms = startMs + x / pps * 1000;
      final texture = 0.62 + 0.38 * math.sin(x * 1.37).abs();
      final h = math.max(3.0, _level(ms) * texture * (size.height - 10));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, mid), width: 2, height: h), const Radius.circular(1)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LanePainter old) =>
      old.startMs != startMs || old.widthPx != widthPx || old.wave != wave || old.songMs != songMs;
}
