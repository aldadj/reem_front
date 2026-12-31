import 'dart:convert';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/auth_service.dart';
import '../services/session_manager.dart';
import '../utils/media_url.dart';
import 'hashtag_screen.dart';
import '../services/web_media.dart';
import 'media_editor_screen.dart';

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

  /// Rouvre le brouillon dans l'éditeur, comme une vidéo qu'on importe.
  Future<void> _edit(Map<String, dynamic> draft) async {
    setState(() => _busy = true);
    try {
      final url = toVideoModel(draft).videoUrl;
      final res = await http.get(Uri.parse(url));
      if (res.statusCode != 200) throw 'Erreur ${res.statusCode}';
      final id = int.parse('${draft['id']}');
      late final MediaEditorScreen editor;
      if (kIsWeb) {
        editor = MediaEditorScreen(webMedia: [WebMedia(res.bodyBytes, 'brouillon.mp4')], replaceDraftId: id);
      } else {
        final file = File('${Directory.systemTemp.path}/brouillon_$id.mp4');
        await file.writeAsBytes(res.bodyBytes);
        editor = MediaEditorScreen(mediaPaths: [file.path], replaceDraftId: id);
      }
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => editor));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Impossible d’ouvrir le brouillon ($e).')));
    }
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
              // Même disposition que « Communauté » : grandes cartes en grille
              : GridView.builder(
                  padding: const EdgeInsets.all(10),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 240, mainAxisSpacing: 14, crossAxisSpacing: 10, childAspectRatio: .66),
                  itemCount: _drafts.length,
                  itemBuilder: (context, i) {
                    final d = _drafts[i];
                    final thumb = videoThumbnailUrl(d);
                    return GestureDetector(
                      onTap: () => _edit(d),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Stack(fit: StackFit.expand, children: [
                          Container(color: Colors.black26),
                          if (thumb != null) Image.network(thumb, fit: BoxFit.cover),
                          Positioned(
                            left: 0, right: 0, bottom: 0,
                            child: Container(
                              color: Colors.black54,
                              child: Row(children: [
                                TextButton(onPressed: () => _act(d, delete: false), child: const Text('Publier', style: TextStyle(color: Colors.white))),
                                const Spacer(),
                                IconButton(tooltip: 'Supprimer', onPressed: () => _act(d, delete: true), icon: const Icon(Icons.delete_outline, color: Colors.white)),
                              ]),
                            ),
                          ),
                        ]),
                      ),
                    );
                  },
                ),
    );
  }
}
