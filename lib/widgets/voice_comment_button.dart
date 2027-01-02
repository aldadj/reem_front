import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../services/auth_service.dart';
import '../services/session_manager.dart';
import '../services/voice_file.dart';
import '../theme/reem_theme.dart';

/// Micro des commentaires : un appui enregistre, un second envoie (30 s au plus).
class VoiceCommentButton extends StatefulWidget {
  const VoiceCommentButton({super.key, required this.videoId, required this.onSent, this.parentId});
  final int videoId;
  final int? parentId;
  final void Function(Map<String, dynamic> comment, int? parentId) onSent;

  @override
  State<VoiceCommentButton> createState() => _VoiceCommentButtonState();
}

class _VoiceCommentButtonState extends State<VoiceCommentButton> {
  final _recorder = AudioRecorder();
  Timer? _timer;
  bool _recording = false, _sending = false;
  int _seconds = 0;
  String _ext = 'wav';

  @override
  void dispose() {
    _timer?.cancel();
    _recorder.dispose(); // fermer le panneau abandonne l'enregistrement
    super.dispose();
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _start() async {
    if (!SessionManager().isAuthenticated) return _say('Connecte-toi pour commenter.');
    try {
      if (!await _recorder.hasPermission()) return _say('Autorise le micro, puis réessaie.');
      AudioEncoder? encoder;
      for (final e in kIsWeb ? [AudioEncoder.opus, AudioEncoder.aacLc, AudioEncoder.wav] : [AudioEncoder.aacLc, AudioEncoder.wav]) {
        if (await _recorder.isEncoderSupported(e)) {
          encoder = e;
          break;
        }
      }
      if (encoder == null) return _say('Cet appareil ne permet pas d’enregistrer.');
      _ext = encoder == AudioEncoder.opus ? 'webm' : (encoder == AudioEncoder.aacLc ? 'm4a' : 'wav');
      var path = '';
      if (!kIsWeb) path = '${(await getTemporaryDirectory()).path}/commentaire.$_ext';
      await _recorder.start(RecordConfig(encoder: encoder, sampleRate: kIsWeb ? 48000 : 44100, numChannels: 1), path: path);
      if (!mounted) return;
      setState(() {
        _recording = true;
        _seconds = 0;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _seconds++);
        if (_seconds >= 30) _stopAndSend();
      });
    } catch (_) {
      if (mounted) _say('Micro indisponible.');
    }
  }

  Future<void> _stopAndSend() async {
    if (!_recording) return;
    _timer?.cancel();
    final seconds = _seconds;
    final parent = widget.parentId;
    setState(() {
      _recording = false;
      _sending = true;
    });
    try {
      final path = await _recorder.stop();
      if (path == null || seconds < 1) return;
      final request = http.MultipartRequest('POST', Uri.parse('${AuthService.baseUrl}/videos/${widget.videoId}/voice-comments'))
        ..headers.addAll({'Accept': 'application/json', 'Authorization': 'Bearer ${SessionManager().authToken}'})
        ..fields['duration_seconds'] = '${seconds.clamp(1, 30)}'
        ..files.add(http.MultipartFile.fromBytes('audio', await readRecordedBytes(path), filename: 'vocal.$_ext'));
      if (parent != null) request.fields['parent_id'] = '$parent';
      final res = await http.Response.fromStream(await request.send().timeout(const Duration(seconds: 60)));
      if (res.statusCode != 201) throw res.statusCode;
      widget.onSent(Map<String, dynamic>.from(jsonDecode(res.body) as Map), parent);
    } catch (_) {
      if (mounted) _say('Vocal non envoyé. Réessaie.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (_recording)
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Text('● $_seconds s', style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w700)),
        ),
      IconButton.filled(
        tooltip: _recording ? 'Envoyer le vocal' : 'Commentaire vocal',
        onPressed: _sending ? null : (_recording ? _stopAndSend : _start),
        style: IconButton.styleFrom(backgroundColor: _recording ? Colors.red : ReemColors.primary.withValues(alpha: 0.35)),
        icon: _sending
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(_recording ? Icons.send_rounded : Icons.mic_rounded, color: Colors.white),
      ),
    ]);
  }
}
