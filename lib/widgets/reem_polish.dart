import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/reem_theme.dart';

/// Disque musical qui tourne pendant la lecture (signature des apps de vidéos courtes).
class SpinningDisc extends StatefulWidget {
  const SpinningDisc({super.key, required this.spinning, this.size = 40});

  final bool spinning;
  final double size;

  @override
  State<SpinningDisc> createState() => _SpinningDiscState();
}

class _SpinningDiscState extends State<SpinningDisc> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(seconds: 5));
    if (widget.spinning) _c.repeat();
  }

  @override
  void didUpdateWidget(covariant SpinningDisc old) {
    super.didUpdateWidget(old);
    if (widget.spinning && !_c.isAnimating) {
      _c.repeat();
    } else if (!widget.spinning && _c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _c,
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const SweepGradient(
            colors: [Color(0xFF1A1426), Color(0xFF3A2A5C), Color(0xFF1A1426), Color(0xFF3A2A5C), Color(0xFF1A1426)],
          ),
          border: Border.all(color: Colors.white24, width: 1.5),
          boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 8)],
        ),
        child: Center(
          child: Container(
            width: widget.size * 0.5,
            height: widget.size * 0.5,
            decoration: const BoxDecoration(shape: BoxShape.circle, gradient: ReemColors.gradient),
            child: Icon(Icons.music_note_rounded, color: Colors.white, size: widget.size * 0.3),
          ),
        ),
      ),
    );
  }
}

/// Légende : #hashtags en couleur, « voir plus » pour déplier.
class ExpandableCaption extends StatefulWidget {
  const ExpandableCaption({super.key, required this.text, this.secondary});

  final String text;
  final String? secondary;

  @override
  State<ExpandableCaption> createState() => _ExpandableCaptionState();
}

class _ExpandableCaptionState extends State<ExpandableCaption> {
  bool _open = false;

  List<InlineSpan> _spans(String text, TextStyle base) {
    final spans = <InlineSpan>[];
    final re = RegExp(r'(#[\p{L}\p{N}_]+)', unicode: true);
    var last = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start), style: base));
      spans.add(TextSpan(
        text: m.group(0),
        style: base.copyWith(color: const Color(0xFFFFB067), fontWeight: FontWeight.w800),
      ));
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last), style: base));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    const main = TextStyle(color: Colors.white, fontSize: 14.5, height: 1.3, shadows: reemTextShadow);
    const sub = TextStyle(color: Colors.white70, fontSize: 13, height: 1.3, shadows: reemTextShadow);
    final long = widget.text.length + (widget.secondary?.length ?? 0) > 90;

    return GestureDetector(
      onTap: long ? () => setState(() => _open = !_open) : null,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        alignment: Alignment.topLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.text.isNotEmpty)
              Text.rich(
                TextSpan(children: _spans(widget.text, main)),
                maxLines: _open ? null : 2,
                overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
              ),
            if (widget.secondary != null && widget.secondary!.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text.rich(
                TextSpan(children: _spans(widget.secondary!, sub)),
                maxLines: _open ? null : 2,
                overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
              ),
            ],
            if (long)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  _open ? 'voir moins' : 'voir plus',
                  style: const TextStyle(color: Colors.white60, fontSize: 12.5, fontWeight: FontWeight.w700, shadows: reemTextShadow),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Écran de chargement façon « squelette » avec reflet : plus élégant qu'un cercle qui tourne.
class FeedSkeleton extends StatefulWidget {
  const FeedSkeleton({super.key});

  @override
  State<FeedSkeleton> createState() => _FeedSkeletonState();
}

class _FeedSkeletonState extends State<FeedSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _block(double w, double h, {double r = 8, bool circle = false}) => Container(
        width: w,
        height: h,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.10),
          shape: circle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: circle ? null : BorderRadius.circular(r),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF0E0A18),
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          return ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (rect) {
              final t = _c.value * 2.4 - 0.7;
              return LinearGradient(
                begin: Alignment(-1 + t, -0.4),
                end: Alignment(0 + t, 0.4),
                colors: const [Color(0x00FFFFFF), Color(0x40FFFFFF), Color(0x00FFFFFF)],
              ).createShader(rect);
            },
            child: child,
          );
        },
        child: Stack(
          children: [
            Positioned(
              left: 16,
              bottom: 24,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _block(130, 16),
                  const SizedBox(height: 10),
                  _block(MediaQuery.sizeOf(context).width * 0.55, 13),
                  const SizedBox(height: 6),
                  _block(MediaQuery.sizeOf(context).width * 0.38, 13),
                ],
              ),
            ),
            Positioned(
              right: 14,
              bottom: 24,
              child: Column(
                children: [
                  _block(46, 46, circle: true),
                  const SizedBox(height: 22),
                  for (var i = 0; i < 4; i++) ...[
                    _block(34, 34, circle: true),
                    const SizedBox(height: 18),
                  ],
                ],
              ),
            ),
            Center(
              child: Transform.rotate(
                angle: math.pi / 12,
                child: ShaderMask(
                  shaderCallback: (r) => ReemColors.gradient.createShader(r),
                  child: const Text('REEM', style: TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: 4)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
