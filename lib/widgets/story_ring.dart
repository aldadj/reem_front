import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/story_registry.dart';
import '../theme/reem_theme.dart';

/// À mettre autour de n'importe quel avatar : si la personne a une story que tu n'as
/// pas encore vue, un cercle dégradé l'entoure et un toucher ouvre la story.
/// Une fois vue, l'avatar redevient normal (le toucher fait ce qu'il faisait avant).
class StoryRing extends StatelessWidget {
  const StoryRing({super.key, required this.userId, required this.child, this.stroke = 2.6, this.gap = 3.0});

  final int? userId;
  final Widget child;
  final double stroke;
  final double gap; // espace entre l'avatar et le cercle

  @override
  Widget build(BuildContext context) {
    final id = userId;
    if (id == null) return child;

    return ValueListenableBuilder<Map<int, bool>>(
      valueListenable: StoryRegistry.active,
      builder: (context, _, __) {
        if (!StoryRegistry.hasUnseen(id)) return child;
        final out = gap + stroke;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            child,
            Positioned(
              left: -out,
              top: -out,
              right: -out,
              bottom: -out,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => StoryRegistry.open(context, id),
                child: CustomPaint(painter: _RingPainter(stroke)),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.stroke);

  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..shader = const SweepGradient(
        colors: [ReemColors.primary, ReemColors.accent, ReemColors.primary],
        transform: GradientRotation(-math.pi / 2),
      ).createShader(rect);
    canvas.drawCircle(rect.center, (math.min(size.width, size.height) - stroke) / 2, paint);
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.stroke != stroke;
}
