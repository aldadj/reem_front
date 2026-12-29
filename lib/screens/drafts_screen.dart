import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/auth_service.dart';
import '../services/session_manager.dart';
import '../utils/media_url.dart';
import 'hashtag_screen.dart';
import 'video_pager_screen.dart';

/// Brouillons : regarder, publier ou supprimer.
class DraftsScreen extends StatefulWidget {
  const DraftsScreen({super.key});

  @override
  State<DraftsScreen> createState() => _DraftsScreenState();
}

class _DraftsScreenState extends State<DraftsScreen> {
  List<Map<String, dynamic>> _drafts = [];
  bool _busy = true;
  String? _error;

  Map<String, String> get _headers => {
        'Authorization': 'Bearer ${SessionManager().authToken}',
        'Accept': 'application/json',
      };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await http.get(Uri.parse('${AuthService.baseUrl}/drafts'), headers: _headers);
      if (res.statusCode != 200) throw 'Erreur ${res.statusCode}';
      final data = jsonDecode(res.body)['data'] as List;
      _drafts = data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      _error = null;
    } catch (e) {
      _error = 'Impossible de charger les brouillons ($e).';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _act(Map<String, dynamic> draft, {required bool delete}) async {
    if (delete) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Supprimer ce brouillon ?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer')),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final base = AuthService.baseUrl;
    var done = false;
    try {
      final res = delete
          ? await http.delete(Uri.parse('$base/videos/${draft['id']}'), headers: _headers)
          : await http.post(Uri.parse('$base/drafts/${draft['id']}/publish'), headers: _headers);
      done = res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(!done ? 'L’action a échoué. Réessaie.' : delete ? 'Brouillon supprimé.' : 'Vidéo publiée.'),
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mes brouillons')),
      body: _busy
          ? const Center(child: CircularProgressIndicator())
          : _error != null || _drafts.isEmpty
              ? Center(child: Text(_error ?? 'Aucun brouillon.'))
              : ListView.builder(
                  itemCount: _drafts.length,
                  itemBuilder: (context, i) {
                    final d = _drafts[i];
                    final thumb = videoThumbnailUrl(d);
                    return ListTile(
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => VideoPagerScreen(videos: [toVideoModel(d)]),
                      )),
                      leading: SizedBox(
                        width: 48,
                        child: thumb == null
                            ? const Icon(Icons.movie_outlined)
                            : Image.network(thumb, fit: BoxFit.cover),
                      ),
                      title: Text((d['description'] ?? 'Sans description').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(onPressed: () => _act(d, delete: false), child: const Text('Publier')),
                          IconButton(
                            tooltip: 'Supprimer',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _act(d, delete: true),
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}
