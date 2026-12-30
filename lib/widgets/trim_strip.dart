import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/reem_theme.dart';

/// Bande de découpe façon TikTok : toute la vidéo tient dans la largeur de l'écran,
/// avec ses miniatures. Les deux poignées suivent le doigt EXACTEMENT (position absolue) :
/// un seul geste suffit pour aller d'un bout à l'autre.
///
///  • Zone tactile large (≈ 30 px de chaque côté de la poignée).
///  • Glisser le doigt vers le HAUT ou le BAS, hors de la bande : mode précis (déplacement ralenti).
///  • Vidéo longue (> [windowMs]) : la bande est zoomée ; la toucher et la glisser la fait défiler,
///    et une poignée tenue près du bord fait défiler automatiquement, de plus en plus vite.
///  • Pendant le geste, rien n'est recalculé hors de ce widget : seule la bande est redessinée.
///    Le lecteur reçoit [onScrub] (aperçu de l'image sous la poignée) et la validation n'a lieu
///    qu'au relâchement ([onCommit]). Aucun appel FFmpeg pendant le glissement.
class TrimStrip extends StatefulWidget {
  const TrimStrip({
    super.key,
    required this.sourceMs,
    required this.startMs,
    required this.endMs,
    required this.frames,
    required this.playhead,
    required this.onScrubStart,
    required this.onScrub,
    required this.onCommit,
    required this.onSeek,
    this.minMs = 500,
    this.maxMs,
    this.windowMs = 120000,
    this.fineFactor = 0.2,
    this.height = 62,
  });

  final double sourceMs;
  final double startMs;
  final double endMs;
  final List<ImageProvider> frames;
  final ValueListenable<double> playhead; // position de lecture (ms, dans le fichier d'origine)
  final VoidCallback onScrubStart;
  final void Function(double ms, bool isStart) onScrub;
  final void Function(double startMs, double endMs, bool movedStart) onCommit;
  final ValueChanged<double> onSeek;
  final double minMs;
  final double? maxMs; // durée maximale gardée (limite de publication)
  final double windowMs; // durée visible à la fois avant de zoomer la bande
  final double fineFactor; // 0.2 = 5× plus lent en mode précis
  final double height;

  @override
  State<TrimStrip> createState() => _TrimStripState();
}

enum _Target { none, start, end, body }

class _TrimStripState extends State<TrimStrip> {
  static const double _padX = 22; // marge de chaque côté (laisse la place aux poignées)
  static const double _dragSpeed = 3; // la bande défile 3 fois plus vite que le doigt
  static const double _handleW = 18;
  static const double _grab = 30; // demi-largeur de la zone tactile d'une poignée

  late double _start;
  late double _end;
  double _scroll = 0; // décalage de la bande zoomée (px)
  _Target _target = _Target.none;
  double _grabOffset = 0; // écart entre le doigt et le bord de la poignée au toucher
  bool _fine = false;
  double _fineAnchorX = 0;
  double _fineAnchorMs = 0;
  double _lastX = 0;
  double _viewW = 1;
  Timer? _edgeTimer;
  double _edgeSpeed = 0; // px / s (négatif = vers la gauche)
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _start = widget.startMs;
    _end = widget.endMs;
  }

  @override
  void didUpdateWidget(covariant TrimStrip old) {
    super.didUpdateWidget(old);
    if (!_dragging) {
      _start = widget.startMs;
      _end = widget.endMs;
    }
  }

  @override
  void dispose() {
    _edgeTimer?.cancel();
    super.dispose();
  }

  double get _source => math.max(1.0, widget.sourceMs);
  double get _contentW => _viewW * math.max(1.0, _source / widget.windowMs);
  double get _maxScroll => math.max(0.0, _contentW - _viewW);

  double _msToX(double ms) => _padX + ms / _source * _contentW - _scroll;
  double _xToMs(double x) => ((x - _padX + _scroll) / _contentW * _source).clamp(0.0, _source).toDouble();

  double _limitStart(double ms) {
    var lo = 0.0;
    if (widget.maxMs != null) lo = math.max(lo, _end - widget.maxMs!);
    return ms.clamp(lo, math.max(lo, _end - widget.minMs)).toDouble();
  }

  double _limitEnd(double ms) {
    var hi = _source;
    if (widget.maxMs != null) hi = math.min(hi, _start + widget.maxMs!);
    return ms.clamp(math.min(hi, _start + widget.minMs), hi).toDouble();
  }

  void _down(DragStartDetails d) {
    final x = d.localPosition.dx;
    final sx = _msToX(_start);
    final ex = _msToX(_end);
    final dl = (x - (sx - _handleW / 2)).abs();
    final dr = (x - (ex + _handleW / 2)).abs();
    if (math.min(dl, dr) <= _grab) {
      // Deux poignées proches : on prend celle du côté touché
      final pickStart = dl < dr || (dl == dr && x < (sx + ex) / 2);
      _target = pickStart ? _Target.start : _Target.end;
      _grabOffset = pickStart ? x - sx : x - ex;
      _dragging = true;
      _fine = false;
      _lastX = x;
      widget.onScrubStart();
      HapticFeedback.selectionClick();
    } else {
      _target = _Target.body;
      _lastX = x;
    }
  }

  void _move(DragUpdateDetails d) {
    final x = d.localPosition.dx;
    final y = d.localPosition.dy;
    if (_target == _Target.body) {
      if (_maxScroll > 0) {
        setState(() => _scroll = (_scroll - (x - _lastX) * _dragSpeed).clamp(0.0, _maxScroll).toDouble());
      }
      _lastX = x;
      return;
    }
    if (_target == _Target.none) return;
    final dx = x - _lastX;
    _lastX = x;

    // Mode précis : le doigt s'éloigne verticalement de la bande
    final wantFine = y < -26 || y > widget.height + 26;
    final isStart = _target == _Target.start;
    if (wantFine != _fine) {
      _fine = wantFine;
      _fineAnchorX = x;
      _fineAnchorMs = isStart ? _start : _end;
      HapticFeedback.lightImpact();
    }

    double ms;
    if (_fine) {
      ms = _fineAnchorMs + (x - _fineAnchorX) / _contentW * _source * widget.fineFactor;
    } else {
      // La poignée va 3 fois plus vite que le doigt (mode précis : glisser vers le haut)
      ms = (isStart ? _start : _end) + dx * _dragSpeed * _source / _contentW;
    }
    _apply(ms, isStart);

    // Au bord de l'écran : ça continue tout seul tant qu'on n'a pas lâché.
    // _edgeSpeed est ici en millisecondes de vidéo par seconde.
    if (!_fine) {
      const zone = 60.0;
      final rate = math.max(8000.0, _source / 3); // toute la vidéo en 3 secondes environ
      final left = x < zone && (dx < 0 || _edgeSpeed < 0);
      final right = x > _viewW - zone && (dx > 0 || _edgeSpeed > 0);
      _edgeSpeed = left ? -rate : (right ? rate : 0);
      _edgeTimer ??= Timer.periodic(const Duration(milliseconds: 16), _edgeTick);
    } else {
      _edgeSpeed = 0;
    }
  }

  void _edgeTick(Timer t) {
    if (_edgeSpeed == 0 || !_dragging) return;
    final isStart = _target == _Target.start;
    _apply((isStart ? _start : _end) + _edgeSpeed * 0.016, isStart);
    // La bande suit la poignée pour qu'elle reste visible
    final x = _msToX(isStart ? _start : _end);
    final over = x > _viewW - _padX ? x - (_viewW - _padX) : (x < _padX ? x - _padX : 0.0);
    if (over != 0) setState(() => _scroll = (_scroll + over).clamp(0.0, _maxScroll).toDouble());
  }

  void _apply(double ms, bool isStart) {
    final before = isStart ? _start : _end;
    setState(() {
      if (isStart) {
        _start = _limitStart(ms);
      } else {
        _end = _limitEnd(ms);
      }
    });
    final now = isStart ? _start : _end;
    if (now != before) widget.onScrub(isStart ? _start : math.max(_start, _end - 120), isStart);
    // Petit « clac » quand on atteint une limite
    if ((now - ms).abs() > 1 && (before - now).abs() < 0.5) {
      HapticFeedback.selectionClick();
    }
  }

  void _up([DragEndDetails? _]) {
    _edgeTimer?.cancel();
    _edgeTimer = null;
    _edgeSpeed = 0;
    final t = _target;
    _target = _Target.none;
    if (t == _Target.start || t == _Target.end) {
      _dragging = false;
      _fine = false;
      widget.onCommit(_start, _end, t == _Target.start);
    }
  }

  String _clock(double ms) {
    final s = ms / 1000;
    final m = s ~/ 60;
    final r = s - m * 60;
    return m > 0 ? '$m:${r.toStringAsFixed(1).padLeft(4, '0')}' : '${r.toStringAsFixed(1)} s';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(_padX, 0, _padX, 4),
          child: Row(
            children: [
              Text(_clock(_start), style: const TextStyle(color: Colors.white60, fontSize: 11.5, fontWeight: FontWeight.w600)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  gradient: ReemColors.gradient,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _fine ? 'Précis · ${_clock(_end - _start)}' : _clock(_end - _start),
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ),
              const Spacer(),
              Text(_clock(_end), style: const TextStyle(color: Colors.white60, fontSize: 11.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        SizedBox(
          height: widget.height,
          child: LayoutBuilder(
            builder: (context, box) {
              _viewW = math.max(1.0, box.maxWidth - 2 * _padX);
              if (_scroll > _maxScroll) _scroll = _maxScroll;
              final sx = _msToX(_start);
              final ex = _msToX(_end);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down, // réagit dès le premier pixel
                onHorizontalDragStart: _down,
                onHorizontalDragUpdate: _move,
                onHorizontalDragEnd: _up,
                onHorizontalDragCancel: _up,
                onTapUp: (d) => widget.onSeek(_xToMs(d.localPosition.dx).clamp(_start, _end).toDouble()),
                child: RepaintBoundary(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Miniatures (clippées à la zone de la bande)
                      Positioned(
                        left: _padX,
                        right: _padX,
                        top: 4,
                        bottom: 4,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Stack(
                            children: [
                              Positioned(
                                left: -_scroll,
                                top: 0,
                                bottom: 0,
                                width: _contentW,
                                child: _Frames(frames: widget.frames),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Parties retirées : assombries
                      Positioned(
                        left: _padX,
                        width: (sx - _padX).clamp(0.0, _viewW).toDouble(),
                        top: 4,
                        bottom: 4,
                        child: const IgnorePointer(child: ColoredBox(color: Color(0xB8000000))),
                      ),
                      Positioned(
                        left: ex.clamp(_padX, _padX + _viewW).toDouble(),
                        right: _padX,
                        top: 4,
                        bottom: 4,
                        child: const IgnorePointer(child: ColoredBox(color: Color(0xB8000000))),
                      ),
                      // Cadre de la partie gardée (dégradé REEM)
                      Positioned(
                        left: sx,
                        width: math.max(0.0, ex - sx),
                        top: 1,
                        bottom: 1,
                        child: const IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.symmetric(horizontal: BorderSide(color: ReemColors.accent, width: 3)),
                            ),
                          ),
                        ),
                      ),
                      // Tête de lecture
                      ValueListenableBuilder<double>(
                        valueListenable: widget.playhead,
                        builder: (context, head, _) {
                          final x = _msToX(head.clamp(_start, _end).toDouble());
                          return Positioned(
                            left: x - 1.25,
                            top: -2,
                            bottom: -2,
                            width: 2.5,
                            child: const IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.all(Radius.circular(2)),
                                  boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 3)],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      // Poignées
                      Positioned(left: sx - _handleW, top: 0, bottom: 0, width: _handleW, child: _grip(true)),
                      Positioned(left: ex, top: 0, bottom: 0, width: _handleW, child: _grip(false)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _grip(bool left) {
    final active = _dragging && ((_target == _Target.start) == left);
    return IgnorePointer(
      child: AnimatedScale(
        scale: active ? 1.12 : 1,
        duration: const Duration(milliseconds: 90),
        child: Container(
          decoration: BoxDecoration(
            gradient: ReemColors.gradient,
            borderRadius: BorderRadius.horizontal(
              left: Radius.circular(left ? 9 : 0),
              right: Radius.circular(left ? 0 : 9),
            ),
            boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 5)],
          ),
          alignment: Alignment.center,
          child: Container(
            width: 3,
            height: 20,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)),
          ),
        ),
      ),
    );
  }
}

class _Frames extends StatelessWidget {
  const _Frames({required this.frames});

  final List<ImageProvider> frames;

  @override
  Widget build(BuildContext context) {
    if (frames.isEmpty) {
      return const DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF2A1F5C), Color(0xFF3B2A7A)])),
      );
    }
    return Row(
      children: [
        for (final f in frames)
          Expanded(
            child: Image(
              image: f,
              fit: BoxFit.cover,
              height: double.infinity,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
              errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF2A1F5C)),
            ),
          ),
      ],
    );
  }
}
