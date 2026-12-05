import 'package:flutter/gestures.dart';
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
  const ExpandableCaption({super.key, required this.text, this.secondary, this.onHashtag});

  final String text;
  final String? secondary;

  /// Appelé avec le hashtag (sans le #) quand on le touche
  final void Function(String tag)? onHashtag;

  @override
  State<ExpandableCaption> createState() => _ExpandableCaptionState();
}

class _ExpandableCaptionState extends State<ExpandableCaption> {
  bool _open = false;
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  List<InlineSpan> _spans(String text, TextStyle base) {
    final spans = <InlineSpan>[];
    final re = RegExp(r'(#[\p{L}\p{N}_]+)', unicode: true);
    var last = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start), style: base));
      final tag = m.group(0)!.substring(1);
      final recognizer = TapGestureRecognizer()..onTap = () => widget.onHashtag?.call(tag);
      _recognizers.add(recognizer);
      spans.add(TextSpan(
        text: m.group(0),
        recognizer: recognizer,
        style: base.copyWith(color: const Color(0xFFFFB067), fontWeight: FontWeight.w800),
      ));
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last), style: base));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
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

/// Petits badges à côté d'un nom : vérifié (coche) et créateur (étoile).
class UserBadges extends StatelessWidget {
  const UserBadges({super.key, this.verified = false, this.creator = false, this.size = 16});

  final bool verified;
  final bool creator;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (!verified && !creator) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (verified)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Tooltip(
              message: 'Compte vérifié',
              child: Icon(Icons.verified_rounded, color: const Color(0xFF3BA0FF), size: size, shadows: reemTextShadow),
            ),
          ),
        if (creator)
          Padding(
            padding: const EdgeInsets.only(left: 3),
            child: Tooltip(
              message: 'Créateur',
              child: ShaderMask(
                shaderCallback: (r) => ReemColors.gradient.createShader(r),
                child: Icon(Icons.star_rounded, color: Colors.white, size: size + 1),
              ),
            ),
          ),
      ],
    );
  }
}
