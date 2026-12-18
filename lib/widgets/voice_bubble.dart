import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../theme/reem_theme.dart';

/// Message vocal : bouton lecture/pause, barre de progression, durée.
class VoiceBubble extends StatefulWidget {
  const VoiceBubble({super.key, required this.url, required this.seconds, required this.fromMe});

  final String url;
  final int seconds;
  final bool fromMe;

  @override
  State<VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends State<VoiceBubble> {
  Player? _player;
  final List<StreamSubscription> _subs = [];
  bool _playing = false;
  bool _loading = false;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;

  @override
  void initState() {
    super.initState();
    _dur = Duration(seconds: widget.seconds);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_player == null) {
      setState(() => _loading = true);
      final p = Player();
      _player = p;
      _subs.add(p.stream.playing.listen((v) {
        if (mounted) setState(() => _playing = v);
      }));
      _subs.add(p.stream.position.listen((v) {
        if (mounted) setState(() => _pos = v);
      }));
      _subs.add(p.stream.duration.listen((v) {
        if (mounted && v > Duration.zero) setState(() => _dur = v);
      }));
      _subs.add(p.stream.completed.listen((done) async {
        if (done && mounted) {
          await p.pause();
          await p.seek(Duration.zero);
          if (mounted) setState(() => _pos = Duration.zero);
        }
      }));
      await p.open(Media(widget.url), play: true);
      if (mounted) setState(() => _loading = false);
      return;
    }
    await _player!.playOrPause();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.fromMe ? Colors.white : context.reem.text;
    final total = _dur.inMilliseconds <= 0 ? 1 : _dur.inMilliseconds;
    final value = (_pos.inMilliseconds / total).clamp(0.0, 1.0).toDouble();
    return SizedBox(
      width: 210,
      child: Row(
        children: [
          GestureDetector(
            onTap: _toggle,
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: widget.fromMe ? Colors.white.withValues(alpha: 0.22) : ReemColors.primary,
                shape: BoxShape.circle,
              ),
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.all(10),
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 24),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: value,
                    minHeight: 4,
                    backgroundColor: fg.withValues(alpha: 0.25),
                    valueColor: AlwaysStoppedAnimation<Color>(widget.fromMe ? Colors.white : ReemColors.primary),
                  ),
                ),
                const SizedBox(height: 5),
                Row(children: [
                  Icon(Icons.mic_rounded, size: 13, color: fg.withValues(alpha: 0.7)),
                  const SizedBox(width: 3),
                  Text(_playing || _pos > Duration.zero ? _fmt(_pos) : _fmt(_dur),
                      style: TextStyle(color: fg.withValues(alpha: 0.8), fontSize: 11.5, fontWeight: FontWeight.w600)),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
