import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/music_models.dart';
import '../models/picked_sound.dart';
import '../services/music_library_service.dart';
import '../services/music_preview_player.dart';
import '../theme/reem_theme.dart';

/// Découpage : forme d'onde, choix du passage (15 / 30 / 60 s), écoute du passage, volumes.
/// Renvoie un [PickedSound] (fichier audio + passage + volumes) ou null.
class MusicTrimScreen extends StatefulWidget {
  const MusicTrimScreen({super.key, required this.track});

  final ReemTrack track;

  @override
  State<MusicTrimScreen> createState() => _MusicTrimScreenState();
}

class _MusicTrimScreenState extends State<MusicTrimScreen> {
  final MusicLibraryService _service = MusicLibraryService();
  final MusicPreview _preview = MusicPreview.instance;

  late ReemTrack _track = widget.track;
  bool _loading = true;
  String? _error;
  bool _busy = false;

  double _duration = 30; // secondes
  double _maxLen = 60;
  static const double _minLen = 5;
  double _start = 0;
  double _end = 30;
  List<int> _lengths = const [15, 30, 60];
  List<double> _wave = const [];

  double _musicVol = 1.0;
  double _origVol = 0.0;

  // geste sur la forme d'onde
  int _mode = 0; // 0 aucun, 1 début, 2 fin, 3 déplacer
  double _grabOffset = 0;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _preview.stop();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final detail = await _service.track(widget.track.id);
      if (!mounted) return;
      _track = detail;
      _duration = detail.duration > 0 ? detail.duration.toDouble() : 30;
      _maxLen = math.min(60.0, math.min(_duration, (detail.maxClipSeconds ?? 60).toDouble()));
      final lens = detail.clipLengths.where((l) => l <= _maxLen).toList();
      _lengths = lens.isEmpty ? [_maxLen.floor()] : lens;
      final first = _lengths.contains(30) ? 30 : _lengths.last;
      _start = 0;
      _end = math.min(_duration, first.toDouble());
      _wave = detail.waveform ?? const [];
      setState(() => _loading = false);
      _playPassage();
    } on MusicException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _playPassage() async {
    try {
      await _preview.play(
        _track,
        startMs: (_start * 1000).round(),
        endMs: (_end * 1000).round(),
        loop: true,
      );
      await _preview.setVolume(_musicVol);
    } on MusicException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast("Impossible d'écouter ce son.");
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
  }

  String _fmt(double seconds) {
    final s = seconds.floor();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  void _chooseLength(int len) {
    HapticFeedback.selectionClick();
    setState(() {
      _end = math.min(_duration, _start + len);
      if (_end - _start < len) _start = math.max(0, _end - len);
    });
    _playPassage();
  }

  // ---- gestes sur la forme d'onde ----

  void _panStart(double x, double width) {
    final sx = _start / _duration * width;
    final ex = _end / _duration * width;
    final nearStart = (x - sx).abs();
    final nearEnd = (x - ex).abs();
    if (nearStart < 24 && nearStart <= nearEnd) {
      _mode = 1;
    } else if (nearEnd < 24) {
      _mode = 2;
    } else if (x > sx && x < ex) {
      _mode = 3;
      _grabOffset = x / width * _duration - _start;
    } else {
      // on touche en dehors : le passage vient se centrer à cet endroit
      final len = _end - _start;
      final center = x / width * _duration;
      setState(() {
        _start = (center - len / 2).clamp(0.0, _duration - len).toDouble();
        _end = _start + len;
      });
      _mode = 3;
      _grabOffset = len / 2;
    }
  }

  void _panUpdate(double x, double width) {
    final sec = (x / width * _duration).clamp(0.0, _duration).toDouble();
    setState(() {
      if (_mode == 1) {
        _start = sec.clamp(math.max(0.0, _end - _maxLen), _end - _minLen).toDouble();
      } else if (_mode == 2) {
        _end = sec.clamp(_start + _minLen, math.min(_duration, _start + _maxLen)).toDouble();
      } else if (_mode == 3) {
        final len = _end - _start;
        _start = (sec - _grabOffset).clamp(0.0, _duration - len).toDouble();
        _end = _start + len;
      }
    });
  }

  void _panEnd() {
    if (_mode != 0) _playPassage();
    _mode = 0;
  }

  Future<void> _confirm() async {
    if (_busy) return;
    setState(() => _busy = true);
    await _preview.stop();
    try {
      final bytes = await _service.downloadAudio(_track);
      if (!mounted) return;
      Navigator.of(context).pop(PickedSound(
        bytes: bytes,
        fileName: 'reem_son_${_track.id}.mp3',
        title: '${_track.title} · ${_track.artistName}',
        trackId: _track.id,
        artistName: _track.artistName,
        coverUrl: _track.cover,
        startMs: (_start * 1000).round(),
        endMs: (_end * 1000).round(),
        musicVolume: _musicVol,
        originalVolume: _origVol,
        durationMs: (_duration * 1000).round(),
        waveform: _wave.isEmpty ? null : _wave,
      ));
    } on MusicException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ReemTheme.dark(),
      child: Scaffold(
        backgroundColor: const Color(0xFF06030F),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          title: const Text('Choisir le passage', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        body: SafeArea(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: ReemColors.primary))
              : _error != null
                  ? _errorView()
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 620),
                        child: _content(),
                      ),
                    ),
        ),
      ),
    );
  }

  Widget _errorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.music_off_rounded, color: Colors.white38, size: 44),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.4)),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Retour')),
          ],
        ),
      ),
    );
  }

  Widget _content() {
    final length = _end - _start;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _trackHeader(),
                const SizedBox(height: 22),
                _waveform(),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_fmt(_start), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
                    Text(
                      '${length.round()} s sélectionnées',
                      style: const TextStyle(color: ReemColors.accent, fontWeight: FontWeight.w800),
                    ),
                    Text(_fmt(_end), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final l in _lengths)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: _lengthChip(l),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Center(child: _playButton()),
                const SizedBox(height: 18),
                _slider(
                  icon: Icons.music_note_rounded,
                  label: 'Volume de la musique',
                  value: _musicVol,
                  onChanged: (v) {
                    setState(() => _musicVol = v);
                    _preview.setVolume(v);
                  },
                ),
                _slider(
                  icon: Icons.videocam_rounded,
                  label: 'Volume du son d\'origine de la vidéo',
                  value: _origVol,
                  onChanged: (v) => setState(() => _origVol = v),
                ),
                const SizedBox(height: 6),
                _licenseNote(),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
          child: SizedBox(
            width: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(16)),
              child: ElevatedButton.icon(
                onPressed: _busy ? null : _confirm,
                icon: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_rounded),
                label: Text(_busy ? 'Préparation du son…' : 'Utiliser ce passage'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _trackHeader() {
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 68,
            height: 68,
            child: _track.cover.isEmpty
                ? Container(color: ReemColors.surfaceHigh, child: const Icon(Icons.music_note_rounded, color: Colors.white38))
                : Image.network(_track.cover, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: ReemColors.surfaceHigh)),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_track.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text('${_track.artistName} · ${_track.durationLabel}', style: const TextStyle(color: ReemColors.textMuted, fontSize: 13)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _waveform() {
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _panStart(d.localPosition.dx, width),
          onPanUpdate: (d) => _panUpdate(d.localPosition.dx, width),
          onPanEnd: (_) => _panEnd(),
          onPanCancel: _panEnd,
          child: SizedBox(
            height: 110,
            width: width,
            child: ValueListenableBuilder<Duration>(
              valueListenable: _preview.position,
              builder: (context, pos, _) => CustomPaint(
                painter: _WavePainter(
                  wave: _wave,
                  startFrac: _start / _duration,
                  endFrac: _end / _duration,
                  playFrac: _preview.currentId.value == _track.id ? (pos.inMilliseconds / 1000 / _duration).clamp(0.0, 1.0).toDouble() : -1,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _lengthChip(int len) {
    final selected = ((_end - _start).round() - len).abs() <= 1;
    return GestureDetector(
      onTap: () => _chooseLength(len),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        decoration: BoxDecoration(
          gradient: selected ? ReemColors.gradient : null,
          color: selected ? null : ReemColors.surfaceHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text('$len s', style: TextStyle(color: selected ? Colors.white : Colors.white70, fontWeight: FontWeight.w800)),
      ),
    );
  }

  Widget _playButton() {
    return ValueListenableBuilder<int?>(
      valueListenable: _preview.currentId,
      builder: (context, current, _) => ValueListenableBuilder<bool>(
        valueListenable: _preview.playing,
        builder: (context, playing, _) {
          final active = current == _track.id && playing;
          return GestureDetector(
            onTap: () {
              if (current == _track.id && playing) {
                _preview.pause();
              } else if (current == _track.id) {
                _preview.resume();
              } else {
                _playPassage();
              }
            },
            child: Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(gradient: ReemColors.gradient, shape: BoxShape.circle),
              child: Icon(active ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 36),
            ),
          );
        },
      ),
    );
  }

  Widget _slider({required IconData icon, required String label, required double value, required ValueChanged<double> onChanged}) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: Colors.white54, size: 17),
              const SizedBox(width: 6),
              Expanded(child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600))),
              Text('${(value * 100).round()} %', style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(activeTrackColor: ReemColors.primary, thumbColor: ReemColors.accent, inactiveTrackColor: Colors.white12),
            child: Slider(value: value, onChanged: onChanged),
          ),
        ],
      ),
    );
  }

  Widget _licenseNote() {
    final parts = <String>[
      if (_track.licensor != null && _track.licensor!.isNotEmpty) 'Licence : ${_track.licensor}',
      if (_track.licenseType != null) '(${_track.licenseType!.toUpperCase()})',
      if (_track.maxClipSeconds != null) 'Extrait limité à ${_track.maxClipSeconds} s.',
      'Le titre et l\'artiste seront affichés sur ta vidéo.',
    ];
    return Text(parts.join(' '), style: const TextStyle(color: Colors.white38, fontSize: 11.5, height: 1.4));
  }
}

class _WavePainter extends CustomPainter {
  const _WavePainter({required this.wave, required this.startFrac, required this.endFrac, required this.playFrac});

  final List<double> wave;
  final double startFrac;
  final double endFrac;
  final double playFrac;

  @override
  void paint(Canvas canvas, Size size) {
    final bars = wave.isEmpty ? 60 : wave.length;
    final slot = size.width / bars;
    final barWidth = math.max(2.0, slot * 0.62);
    final mid = size.height / 2;

    final inside = Paint()
      ..shader = ReemColors.gradient.createShader(Rect.fromLTWH(startFrac * size.width, 0, math.max(1, (endFrac - startFrac) * size.width), size.height));
    final outside = Paint()..color = Colors.white24;

    for (var i = 0; i < bars; i++) {
      final v = wave.isEmpty ? 0.35 + 0.25 * math.sin(i * 0.7).abs() : wave[i].clamp(0.05, 1.0).toDouble();
      final h = math.max(4.0, v * size.height * 0.92);
      final x = i * slot + (slot - barWidth) / 2;
      final frac = (i + 0.5) / bars;
      final paint = (frac >= startFrac && frac <= endFrac) ? inside : outside;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, mid - h / 2, barWidth, h), Radius.circular(barWidth / 2)), paint);
    }

    // cadre du passage + poignées
    final sx = startFrac * size.width;
    final ex = endFrac * size.width;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(sx, 2, ex, size.height - 2), const Radius.circular(10)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = ReemColors.accent,
    );
    final handle = Paint()..color = Colors.white;
    for (final x in [sx, ex]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, mid), width: 7, height: 38), const Radius.circular(4)),
        handle,
      );
    }

    if (playFrac >= 0) {
      final px = playFrac * size.width;
      canvas.drawLine(Offset(px, 0), Offset(px, size.height), Paint()..color = Colors.white..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) =>
      old.startFrac != startFrac || old.endFrac != endFrac || old.playFrac != playFrac || old.wave != wave;
}
