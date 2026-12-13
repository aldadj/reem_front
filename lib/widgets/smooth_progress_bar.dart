import 'dart:async';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart';

/// Barre d'avancement fine collée en bas de la vidéo (identique pour toutes les vidéos du fil).
/// Elle est dessinée à chaque image de l'écran (60 fois par seconde) en estimant la position entre deux
/// mesures du lecteur : le trait avance sans à-coups. Toucher ou faire glisser pour se déplacer dans la vidéo.
class SmoothProgressBar extends StatefulWidget {
  const SmoothProgressBar({super.key, required this.player});

  final Player player;

  @override
  State<SmoothProgressBar> createState() => _SmoothProgressBarState();
}

class _SmoothProgressBarState extends State<SmoothProgressBar> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final List<StreamSubscription> _subs = [];

  int _posMs = 0;
  int _durMs = 0;
  bool _playing = false;
  double _rate = 1.0;
  int _stampUs = 0; // moment (µs) où _posMs a été reçue
  double _shownMs = 0;
  bool _dragging = false;
  double _dragFraction = 0;
  int _lastSeekUs = 0;

  int get _nowUs => DateTime.now().microsecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    final p = widget.player;
    _posMs = p.state.position.inMilliseconds;
    _durMs = p.state.duration.inMilliseconds;
    _playing = p.state.playing;
    _rate = p.state.rate;
    _stampUs = _nowUs;
    _shownMs = _posMs.toDouble();
    _subs.add(p.stream.position.listen((d) {
      _posMs = d.inMilliseconds;
      _stampUs = _nowUs;
    }));
    _subs.add(p.stream.duration.listen((d) => _durMs = d.inMilliseconds));
    _subs.add(p.stream.playing.listen((v) {
      _posMs = widget.player.state.position.inMilliseconds;
      _stampUs = _nowUs;
      _playing = v;
    }));
    _subs.add(p.stream.rate.listen((v) => _rate = v));
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _onTick(Duration _) {
    if (_dragging || !mounted) return;
    double est = _posMs.toDouble();
    if (_playing) est += (_nowUs - _stampUs) / 1000.0 * _rate;
    if (_durMs > 0 && est > _durMs) est = _durMs.toDouble();
    // petite correction du lecteur vers l'arrière : on la lisse au lieu de faire reculer le trait
    if (est < _shownMs && _shownMs - est < 400) est = _shownMs;
    if ((est - _shownMs).abs() < 0.5) return;
    setState(() => _shownMs = est);
  }

  void _seek(double fraction, {bool force = false}) {
    if (_durMs <= 0) return;
    final now = _nowUs;
    if (!force && now - _lastSeekUs < 60000) return; // un déplacement toutes les 60 ms au plus
    _lastSeekUs = now;
    widget.player.seek(Duration(milliseconds: (_durMs * fraction.clamp(0.0, 1.0)).round()));
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          double fractionAt(double dx) => width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0);
          final fraction = _dragging ? _dragFraction : (_durMs > 0 ? (_shownMs / _durMs).clamp(0.0, 1.0) : 0.0);

          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            dragStartBehavior: DragStartBehavior.down,
            onTapDown: (d) => _seek(fractionAt(d.localPosition.dx), force: true),
            onTap: () {}, // le toucher sur la barre ne doit pas mettre la vidéo en pause
            onHorizontalDragStart: (d) {
              setState(() {
                _dragging = true;
                _dragFraction = fractionAt(d.localPosition.dx);
              });
            },
            onHorizontalDragUpdate: (d) {
              final f = fractionAt(d.localPosition.dx);
              setState(() => _dragFraction = f);
              _seek(f);
            },
            onHorizontalDragEnd: (_) {
              _seek(_dragFraction, force: true);
              setState(() {
                _dragging = false;
                _shownMs = _durMs * _dragFraction;
                _stampUs = _nowUs;
                _posMs = _shownMs.round();
              });
            },
            onHorizontalDragCancel: () => setState(() => _dragging = false),
            child: SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16), // un peu au-dessus du bas de l'écran
                child: Stack(
                alignment: Alignment.bottomLeft,
                clipBehavior: Clip.none,
                children: [
                  // rail discret
                  Container(height: _dragging ? 5 : 2.5, color: const Color(0x38FFFFFF)),
                  // trait d'avancement
                  Container(
                    height: _dragging ? 5 : 2.5,
                    width: width * fraction,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      boxShadow: [BoxShadow(color: Color(0x66000000), blurRadius: 2)],
                    ),
                  ),
                  if (_dragging)
                    Positioned(
                      left: (width * fraction - 6).clamp(0.0, width - 12),
                      bottom: -3.5,
                      child: Container(width: 12, height: 12, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
                    ),
                ],
              ),
              ),
            ),
          );
        },
      ),
    );
  }
}
