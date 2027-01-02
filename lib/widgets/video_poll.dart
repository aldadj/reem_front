import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/auth_service.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';

/// Sondage ou quiz posé sur une vidéo. L'auteur peut le créer et le retirer.
class VideoPoll extends StatefulWidget {
  const VideoPoll({super.key, required this.videoId, required this.isOwner});
  final int videoId;
  final bool isOwner;

  @override
  State<VideoPoll> createState() => _VideoPollState();
}

class _VideoPollState extends State<VideoPoll> {
  Map<String, dynamic>? _poll;
  bool _loaded = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _send('GET');
  }

  Future<void> _send(String method, {String path = '', Map<String, dynamic>? body}) async {
    if (_busy) return;
    _busy = true;
    try {
      final token = SessionManager().authToken;
      final request = http.Request(method, Uri.parse('${AuthService.baseUrl}/videos/${widget.videoId}/poll$path'))
        ..headers.addAll({'Accept': 'application/json', 'Content-Type': 'application/json'});
      if (token != null && '$token'.isNotEmpty) request.headers['Authorization'] = 'Bearer $token';
      if (body != null) request.body = jsonEncode(body);
      final res = await http.Response.fromStream(await request.send());
      if (res.statusCode >= 300) throw res.statusCode;
      final poll = jsonDecode(res.body)['poll'];
      if (mounted) {
        setState(() {
          _poll = poll == null ? null : Map<String, dynamic>.from(poll as Map);
          _loaded = true;
        });
      }
    } catch (_) {
      if (mounted && method != 'GET') {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('L’action a échoué. Réessaie.')));
      }
    } finally {
      _busy = false;
    }
  }

  void _vote(int i) {
    if (!SessionManager().isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Connecte-toi pour voter.')));
      return;
    }
    _send('POST', path: '/vote', body: {'choice': i});
  }

  Future<void> _create() async {
    final question = TextEditingController();
    final options = List.generate(4, (_) => TextEditingController());
    int? correct;
    final body = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Sondage ou quiz'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: question, maxLength: 120, decoration: const InputDecoration(labelText: 'Question')),
              for (var i = 0; i < 4; i++)
                Row(children: [
                  Expanded(child: TextField(controller: options[i], maxLength: 40, decoration: InputDecoration(labelText: 'Choix ${i + 1}${i > 1 ? ' (facultatif)' : ''}'))),
                  IconButton(
                    tooltip: 'Bonne réponse (quiz)',
                    icon: Icon(correct == i ? Icons.check_circle : Icons.check_circle_outline, color: correct == i ? Colors.green : null),
                    onPressed: () => set(() => correct = correct == i ? null : i),
                  ),
                ]),
              const Text('Coche une bonne réponse pour en faire un quiz.', style: TextStyle(fontSize: 12)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                final filled = [for (var i = 0; i < 4; i++) if (options[i].text.trim().isNotEmpty) i];
                if (question.text.trim().isEmpty || filled.length < 2) return;
                final answer = correct == null ? -1 : filled.indexOf(correct!);
                Navigator.pop(ctx, {
                  'question': question.text.trim(),
                  'options': [for (final i in filled) options[i].text.trim()],
                  if (answer >= 0) 'correct': answer,
                });
              },
              child: const Text('Publier'),
            ),
          ],
        ),
      ),
    );
    if (body != null) await _send('POST', body: body);
  }

  @override
  Widget build(BuildContext context) {
    final poll = _poll;
    if (poll == null) {
      if (!_loaded || !widget.isOwner) return const SizedBox.shrink();
      return TextButton.icon(
        onPressed: _create,
        style: TextButton.styleFrom(backgroundColor: Colors.black45, foregroundColor: Colors.white),
        icon: const Icon(Icons.poll_rounded, size: 18),
        label: const Text('Ajouter un sondage'),
      );
    }
    final options = List<String>.from(poll['options'] as List);
    final counts = poll['counts'] == null ? null : List<int>.from(poll['counts'] as List);
    final total = counts?.fold<int>(0, (a, b) => a + b) ?? 0;
    return Container(
      width: 240,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(poll['question'] as String, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        for (var i = 0; i < options.length; i++)
          GestureDetector(
            onTap: counts == null ? () => _vote(i) : null,
            child: Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: poll['correct'] == i ? Colors.greenAccent : poll['mine'] == i ? ReemColors.accent : Colors.white38),
                // La barre se remplit selon la part des votes
                gradient: counts == null
                    ? null
                    : LinearGradient(
                        colors: const [Color(0x997B2CF0), Color(0x997B2CF0), Colors.transparent, Colors.transparent],
                        stops: [0, total == 0 ? 0 : counts[i] / total, total == 0 ? 0 : counts[i] / total, 1],
                      ),
              ),
              child: Row(children: [
                Expanded(child: Text(options[i], style: const TextStyle(color: Colors.white))),
                if (counts != null) Text('${total == 0 ? 0 : (counts[i] * 100 / total).round()} %', style: const TextStyle(color: Colors.white70)),
              ]),
            ),
          ),
        if (widget.isOwner)
          TextButton(onPressed: () => _send('DELETE'), child: Text('Retirer ($total votes)', style: const TextStyle(color: Colors.white70, fontSize: 12))),
      ]),
    );
  }
}
