import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../services/auth_service.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import '../widgets/smooth_progress_bar.dart';
import 'auth_screen.dart';
import 'economy_screens.dart';

const int kMaxEpisodeSeconds = 120;

Map<String, String> _hdr({bool json = true}) => {
  'Accept': 'application/json',
  if (json) 'Content-Type': 'application/json',
  if (SessionManager().authToken != null)
    'Authorization': 'Bearer ${SessionManager().authToken}',
};

Uri _uri(String p) => Uri.parse('${AuthService.baseUrl}$p');

String _err(http.Response r, String fallback) {
  try {
    final d = jsonDecode(r.body);
    if (d is Map && d['message'] != null) return d['message'].toString();
  } catch (_) {}
  return fallback;
}

String _fmt(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

// ─────────────────────────────────────────────────────────────────────────────
// Liste : Découvrir / Mes séries
// ─────────────────────────────────────────────────────────────────────────────

class MiniDramasScreen extends StatefulWidget {
  const MiniDramasScreen({super.key});

  @override
  State<MiniDramasScreen> createState() => _MiniDramasScreenState();
}

class _MiniDramasScreenState extends State<MiniDramasScreen> {
  List<Map<String, dynamic>> _all = [];
  List<Map<String, dynamic>> _mine = [];
  bool _loading = true;

  bool get _signedIn => SessionManager().isAuthenticated;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<List<Map<String, dynamic>>> _get(String path) async {
    try {
      final r = await http
          .get(_uri(path), headers: _hdr())
          .timeout(const Duration(seconds: 25));
      if (r.statusCode != 200) return [];
      final d = jsonDecode(r.body);
      return d is List
          ? [
              for (final e in d)
                if (e is Map) Map<String, dynamic>.from(e),
            ]
          : [];
    } catch (_) {
      return [];
    }
  }

  Future<void> _load() async {
    final res = await Future.wait([
      _get('/series'),
      if (_signedIn) _get('/series/mine/list'),
    ]);
    if (!mounted) return;
    setState(() {
      _all = res[0];
      _mine = _signedIn ? res[1] : [];
      _loading = false;
    });
  }

  Future<void> _create() async {
    if (!_signedIn) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AuthScreen()),
      );
      if (mounted) _load();
      return;
    }
    final id = await Navigator.push<int>(
      context,
      MaterialPageRoute(builder: (_) => const SeriesCreateScreen()),
    );
    if (!mounted) return;
    if (id != null) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => SeriesDetailScreen(id: id)),
      );
    }
    _load();
  }

  Widget _grid(List<Map<String, dynamic>> list, {required String empty}) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _load,
      child: list.isEmpty
          ? ListView(
              children: [
                const SizedBox(height: 90),
                const Icon(
                  Icons.movie_filter_outlined,
                  size: 56,
                  color: ReemColors.textMuted,
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 30),
                  child: Text(
                    empty,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: ReemColors.textMuted),
                  ),
                ),
              ],
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 900;
                return GridView.builder(
              padding: EdgeInsets.symmetric(horizontal: wide ? 28 : 12, vertical: wide ? 18 : 12),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: constraints.maxWidth >= 1400 ? 280 : (wide ? 250 : 210),
                mainAxisSpacing: wide ? 20 : 12,
                crossAxisSpacing: wide ? 20 : 12,
                childAspectRatio: wide ? 0.70 : 0.62,
              ),
              itemCount: list.length,
              itemBuilder: (context, i) {
                final s = list[i];
                final cover = absoluteMediaUrl(s['cover']?.toString());
                final draft = s['status'] != 'published';
                return GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          SeriesDetailScreen(id: int.parse('${s['id']}')),
                    ),
                  ).then((_) => _load()),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF2A1166), Color(0xFF8F55FF)],
                            ),
                          ),
                        ),
                        if (cover != null)
                          Image.network(
                            cover,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const SizedBox(),
                          ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x00000000), Color(0xDD000000)],
                              stops: [0.45, 1],
                            ),
                          ),
                        ),
                        if (draft)
                          Positioned(
                            top: 8,
                            left: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: ReemColors.accent,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'BROUILLON',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          right: 8,
                          top: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.55),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.play_circle_fill_rounded,
                                  color: Color(0xFFFFC83D),
                                  size: 13,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${s['episodes_count']} ép.',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          left: 10,
                          right: 10,
                          bottom: 10,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${s['title']}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14.5,
                                  shadows: reemTextShadow,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Saison ${s['season_number']}',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
                );
              },
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return DefaultTabController(
      length: _signedIn ? 2 : 1,
      child: Scaffold(
        backgroundColor: context.reem.background,
        floatingActionButton: wide ? null : Container(
          decoration: BoxDecoration(
            gradient: ReemColors.gradient,
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                color: ReemColors.primary.withOpacity(0.45),
                blurRadius: 16,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: FloatingActionButton.extended(
            backgroundColor: Colors.transparent,
            elevation: 0,
            focusElevation: 0,
            hoverElevation: 0,
            highlightElevation: 0,
            onPressed: _create,
            icon: const Icon(Icons.add_rounded, color: Colors.white),
            label: const Text(
              'Créer une série',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
        body: Column(
          children: [
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: context.isDarkMode
                      ? const [Color(0xFF2A1166), Color(0xFF0B0714)]
                      : const [Color(0xFFE9E4F0), Color(0xFFF1EEF6)],
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1320),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      wide ? 30 : 6,
                      MediaQuery.paddingOf(context).top + 4,
                      wide ? 30 : 14,
                      14,
                    ),
                    child: Column(
                      children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: context.reem.text,
                          size: 20,
                        ),
                      ),
                      const Icon(
                        Icons.movie_filter_rounded,
                        color: Color(0xFFFFC83D),
                        size: 24,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Mini-dramas',
                          style: TextStyle(
                            color: context.reem.text,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                      if (wide) ...[
                        const SizedBox(width: 20),
                        FilledButton.icon(
                          onPressed: _create,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Créer une série'),
                          style: FilledButton.styleFrom(
                            backgroundColor: ReemColors.primary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                            textStyle: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ],
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(14, 2, 0, 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Des histoires courtes, des épisodes qui s’enchaînent.',
                        style: TextStyle(color: context.reem.textSecondary, fontSize: 13),
                      ),
                    ),
                  ),
                  Container(
                    height: 44,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: context.isDarkMode
                          ? Colors.white.withOpacity(0.08)
                          : context.reem.surface.withOpacity(0.75),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: TabBar(
                      dividerColor: Colors.transparent,
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicator: BoxDecoration(
                        gradient: ReemColors.gradient,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      labelColor: Colors.white,
                      unselectedLabelColor: context.reem.textSecondary,
                      labelStyle: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                      tabs: [
                        const Tab(text: 'Découvrir'),
                        if (_signedIn) const Tab(text: 'Mes séries'),
                      ],
                    ),
                  ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _grid(
                    _all,
                    empty:
                        'Aucune série publiée pour l’instant. Crée la première !',
                  ),
                  if (_signedIn)
                    _grid(
                      _mine,
                      empty:
                          'Tu n’as pas encore de série. Touche « Créer une série ».',
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Création d'une série (la saison est publiée en bloc à la fin)
// ─────────────────────────────────────────────────────────────────────────────

class SeriesCreateScreen extends StatefulWidget {
  const SeriesCreateScreen({super.key});

  @override
  State<SeriesCreateScreen> createState() => _SeriesCreateScreenState();
}

class _SeriesCreateScreenState extends State<SeriesCreateScreen> {
  final _title = TextEditingController();
  final _desc = TextEditingController();
  int _season = 1;
  final _price = TextEditingController(text: '0');
  int _free = 1;
  PlatformFile? _cover;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: kIsWeb,
    );
    if (r != null && r.files.isNotEmpty) setState(() => _cover = r.files.first);
  }

  Future<void> _submit() async {
    if (_title.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Donne un titre à ta série.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final req = http.MultipartRequest('POST', _uri('/series'))
        ..headers.addAll(_hdr(json: false))
        ..fields['title'] = _title.text.trim()
        ..fields['description'] = _desc.text.trim()
        ..fields['season_number'] = '$_season'
        ..fields['price_coins'] = '${int.tryParse(_price.text.trim()) ?? 0}'
        ..fields['free_episodes'] = '$_free';
      final c = _cover;
      if (c != null) {
        if (kIsWeb && c.bytes != null) {
          req.files.add(
            http.MultipartFile.fromBytes('cover', c.bytes!, filename: c.name),
          );
        } else if (c.path != null) {
          req.files.add(await http.MultipartFile.fromPath('cover', c.path!));
        }
      }
      final res = await http.Response.fromStream(
        await req.send().timeout(const Duration(minutes: 2)),
      );
      if (res.statusCode != 201) throw _err(res, 'Création impossible.');
      final id = int.parse('${(jsonDecode(res.body) as Map)['id']}');
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Nouvelle série')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              GestureDetector(
                onTap: _pickCover,
                child: Container(
                  height: 190,
                  decoration: BoxDecoration(
                    color: context.reem.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: context.reem.border),
                  ),
                  child: _cover == null
                      ? const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 40,
                              color: ReemColors.textMuted,
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Affiche de la série (facultatif)',
                              style: TextStyle(color: ReemColors.textMuted),
                            ),
                          ],
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: _cover!.bytes != null
                              ? Image.memory(
                                  _cover!.bytes!,
                                  fit: BoxFit.cover,
                                  width: double.infinity,
                                )
                              : Center(
                                  child: Text(
                                    _cover!.name,
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                ),
                        ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _title,
                maxLength: 150,
                decoration: const InputDecoration(
                  labelText: 'Titre de la série',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _desc,
                maxLines: 4,
                maxLength: 2000,
                decoration: const InputDecoration(labelText: 'Résumé'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text(
                    'Saison',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 14),
                  IconButton(
                    onPressed: _season > 1
                        ? () => setState(() => _season--)
                        : null,
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  Text(
                    '$_season',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  IconButton(
                    onPressed: _season < 50
                        ? () => setState(() => _season++)
                        : null,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Prix de la saison',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _price,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Prix en pièces (0 = gratuite)',
                  helperText:
                      'Tu reçois 70 % de la valeur en F CFA quand un spectateur débloque ta saison.',
                ),
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Épisodes gratuits au début',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    onPressed: _free > 0 ? () => setState(() => _free--) : null,
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  Text(
                    '$_free',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  IconButton(
                    onPressed: _free < 30
                        ? () => setState(() => _free++)
                        : null,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Tu ajouteras ensuite tes épisodes (2 minutes maximum chacun). La saison est publiée EN BLOC : tous les épisodes apparaissent en même temps.',
                style: TextStyle(color: ReemColors.textMuted, height: 1.35),
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Créer et ajouter des épisodes'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Détail d'une série : épisodes, ajout, publication en bloc
// ─────────────────────────────────────────────────────────────────────────────

class SeriesDetailScreen extends StatefulWidget {
  const SeriesDetailScreen({super.key, required this.id});
  final int id;

  @override
  State<SeriesDetailScreen> createState() => _SeriesDetailScreenState();
}

class _SeriesDetailScreenState extends State<SeriesDetailScreen> {
  Map<String, dynamic>? _s;
  bool _loading = true;
  String? _uploading;

  List<Map<String, dynamic>> get _eps => [
    for (final e in (_s?['episodes'] as List? ?? []))
      if (e is Map) Map<String, dynamic>.from(e),
  ];
  bool get _mine =>
      _s?['user'] is Map &&
      '${(_s!['user'] as Map)['id']}' ==
          '${SessionManager().currentUser?['id']}';
  bool get _draft => _s?['status'] != 'published';
  int get _price => int.tryParse('${_s?['price_coins']}') ?? 0;
  bool get _unlocked => _s?['unlocked'] == true || _mine;

  Future<void> _unlock() async {
    final ok = await unlockSeriesFlow(
      context,
      seriesId: widget.id,
      price: _price,
      title: '${_s?['title']}',
    );
    if (ok) {
      _toast('Saison débloquée !');
      _load();
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await http
          .get(_uri('/series/${widget.id}'), headers: _hdr())
          .timeout(const Duration(seconds: 25));
      if (r.statusCode == 200)
        _s = Map<String, dynamic>.from(jsonDecode(r.body) as Map);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// Durée d'un fichier (mobile / ordinateur) pour refuser tout de suite un épisode trop long
  Future<int?> _durationOf(String path) async {
    final p = Player();
    try {
      await p.open(Media(path), play: false);
      final d = await p.stream.duration
          .firstWhere((x) => x > Duration.zero)
          .timeout(const Duration(seconds: 8));
      return d.inSeconds;
    } catch (_) {
      return null;
    } finally {
      await p.dispose();
    }
  }

  Future<void> _addEpisode() async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.video,
      allowMultiple: true,
      withData: kIsWeb,
    );
    if (r == null) return;
    for (final f in r.files) {
      if (!mounted) return;
      setState(() => _uploading = f.name);
      try {
        if (!kIsWeb && f.path != null) {
          final secs = await _durationOf(f.path!);
          if (secs != null && secs > kMaxEpisodeSeconds + 1) {
            _toast(
              '« ${f.name} » dure ${_fmt(secs)} : un épisode fait 2 minutes maximum.',
            );
            continue;
          }
        }
        final req = http.MultipartRequest(
          'POST',
          _uri('/series/${widget.id}/episodes'),
        )..headers.addAll(_hdr(json: false));
        if (kIsWeb && f.bytes != null) {
          req.files.add(
            http.MultipartFile.fromBytes('video', f.bytes!, filename: f.name),
          );
        } else if (f.path != null) {
          req.files.add(await http.MultipartFile.fromPath('video', f.path!));
        } else {
          continue;
        }
        final res = await http.Response.fromStream(
          await req.send().timeout(const Duration(minutes: 10)),
        );
        if (res.statusCode != 201) {
          _toast(_err(res, 'Envoi impossible.'));
        }
      } catch (e) {
        _toast('Envoi impossible : $e');
      }
    }
    if (mounted) setState(() => _uploading = null);
    _load();
  }

  Future<void> _remove(Map<String, dynamic> ep) async {
    await http.delete(
      _uri('/series/${widget.id}/episodes/${ep['id']}'),
      headers: _hdr(),
    );
    _load();
  }

  Future<void> _publish() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.reem.surface,
        title: const Text('Publier la saison ?'),
        content: Text(
          'Les ${_eps.length} épisode(s) seront publiés en bloc, tous en même temps. Tu ne pourras plus les modifier ensuite.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Publier'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final r = await http.post(
      _uri('/series/${widget.id}/publish'),
      headers: _hdr(),
    );
    if (r.statusCode == 200) {
      _toast('Saison publiée !');
      _load();
    } else {
      _toast(_err(r, 'Publication impossible.'));
    }
  }

  Future<void> _deleteSeries() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.reem.surface,
        title: const Text('Supprimer la série ?'),
        content: const Text('Tous les épisodes seront supprimés.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Supprimer',
              style: TextStyle(color: ReemColors.like),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await http.delete(_uri('/series/${widget.id}'), headers: _hdr());
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final cover = absoluteMediaUrl(s?['cover']?.toString());
    final eps = _eps;
    return Scaffold(
      appBar: AppBar(
        title: Text(s?['title']?.toString() ?? 'Série'),
        actions: [
          if (s != null && _mine)
            IconButton(
              tooltip: 'Supprimer',
              onPressed: _deleteSeries,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : s == null
          ? const Center(child: Text('Série introuvable.'))
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                  children: [
                    if (cover != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.network(
                          cover,
                          height: 210,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox(),
                        ),
                      ),
                    const SizedBox(height: 14),
                    Text(
                      '${s['title']}',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Saison ${s['season_number']} · ${eps.length} épisode(s)${s['user'] is Map ? ' · ${(s['user'] as Map)['name']}' : ''}',
                      style: const TextStyle(color: ReemColors.textMuted),
                    ),
                    if ('${s['description'] ?? ''}'.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        '${s['description']}',
                        style: const TextStyle(height: 1.4),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (_price > 0)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ReemColors.gold.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: ReemColors.gold.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.toll_rounded,
                              color: ReemColors.gold,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _mine
                                    ? 'Saison payante : $_price pièces · ${s['free_episodes']} épisode(s) gratuit(s)'
                                    : (_unlocked
                                          ? 'Saison débloquée'
                                          : '${s['free_episodes']} épisode(s) gratuit(s), puis $_price pièces pour toute la saison'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  height: 1.3,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (!_unlocked && !_draft && _price > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: ElevatedButton.icon(
                          onPressed: _unlock,
                          icon: const Icon(Icons.lock_open_rounded),
                          label: Text('Débloquer la saison · $_price pièces'),
                        ),
                      ),
                    if (eps.isNotEmpty && !_draft || (_mine && eps.isNotEmpty))
                      ElevatedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => EpisodePlayerScreen(
                              title: '${s['title']}',
                              episodes: eps,
                              seriesId: widget.id,
                              price: _price,
                            ),
                          ),
                        ).then((_) => _load()),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Regarder la saison'),
                      ),
                    if (_mine && _draft) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ReemColors.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: ReemColors.accent.withValues(alpha: 0.4),
                          ),
                        ),
                        child: const Text(
                          'Brouillon : la saison n’est pas encore visible. Ajoute tes épisodes (2 min max) puis publie-la en bloc.',
                          style: TextStyle(height: 1.35),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    if (_uploading != null)
                      ListTile(
                        leading: const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        title: Text(
                          'Envoi de ${_uploading!}…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    for (var i = 0; i < eps.length; i++)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 54,
                            height: 72,
                            child: eps[i]['thumbnail_path'] != null
                                ? Image.network(
                                    absoluteMediaUrl(
                                          '${eps[i]['thumbnail_path']}',
                                        ) ??
                                        '',
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) =>
                                        ColoredBox(
                                          color: context.reem.surfaceHigh,
                                        ),
                                  )
                                : ColoredBox(
                                    color: context.reem.surfaceHigh,
                                  ),
                          ),
                        ),
                        title: Text(
                          '${eps[i]['title']}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          _fmt(
                            int.tryParse('${eps[i]['duration_seconds']}') ?? 0,
                          ),
                        ),
                        trailing: _mine && _draft
                            ? IconButton(
                                onPressed: () => _remove(eps[i]),
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: ReemColors.like,
                                ),
                              )
                            : Icon(
                                eps[i]['locked'] == true
                                    ? Icons.lock_rounded
                                    : Icons.play_circle_outline_rounded,
                                color: eps[i]['locked'] == true
                                    ? ReemColors.gold
                                    : null,
                              ),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => EpisodePlayerScreen(
                              title: '${s['title']}',
                              episodes: eps,
                              start: i,
                              seriesId: widget.id,
                              price: _price,
                            ),
                          ),
                        ).then((_) => _load()),
                      ),
                  ],
                ),
              ),
            ),
      bottomNavigationBar: s != null && _mine && _draft
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _uploading != null ? null : _addEpisode,
                        icon: const Icon(Icons.video_call_outlined),
                        label: const Text('Ajouter des épisodes'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: eps.isEmpty || _uploading != null
                            ? null
                            : _publish,
                        icon: const Icon(Icons.publish_rounded),
                        label: const Text('Publier la saison'),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Lecteur d'épisodes : plein écran, glisser haut/bas ou boutons, enchaînement automatique
// ─────────────────────────────────────────────────────────────────────────────

class EpisodePlayerScreen extends StatefulWidget {
  const EpisodePlayerScreen({
    super.key,
    required this.title,
    required this.episodes,
    this.start = 0,
    this.seriesId,
    this.price = 0,
    this.authorPhoto,
    this.authorName,
  });
  final String title;
  final List<Map<String, dynamic>> episodes;
  final int start;
  final int? seriesId;
  final int price;
  final String? authorPhoto;
  final String? authorName;

  @override
  State<EpisodePlayerScreen> createState() => _EpisodePlayerScreenState();
}

class _EpisodePlayerScreenState extends State<EpisodePlayerScreen> {
  late final Player _player = Player();
  late final VideoController _video = VideoController(_player);
  late int _i = widget.start;
  late List<Map<String, dynamic>> _eps = widget.episodes;
  StreamSubscription<bool>? _doneSub;
  bool _listOpen = false;

  @override
  void initState() {
    super.initState();
    _doneSub = _player.stream.completed.listen((done) {
      if (done) _go(1);
    });
    _open();
  }

  bool get _locked =>
      _eps[_i]['locked'] == true || _eps[_i]['video_path'] == null;

  void _open() {
    if (_locked) {
      _player.pause();
      return;
    }
    final url = absoluteMediaUrl('${_eps[_i]['video_path']}') ?? '';
    _player.open(Media(url));
  }

  Future<void> _unlock() async {
    final id = widget.seriesId;
    if (id == null) return;
    final ok = await unlockSeriesFlow(
      context,
      seriesId: id,
      price: widget.price,
      title: widget.title,
    );
    if (!ok || !mounted) return;
    final r = await http.get(_uri('/series/$id'), headers: _hdr());
    if (r.statusCode == 200 && mounted) {
      final list = (jsonDecode(r.body) as Map)['episodes'];
      if (list is List) {
        setState(
          () => _eps = [
            for (final e in list)
              if (e is Map) Map<String, dynamic>.from(e),
          ],
        );
        _open();
      }
    }
  }

  void _go(int d) {
    final n = _i + d;
    if (n < 0 || n >= _eps.length || !mounted) return;
    setState(() => _i = n);
    _open();
  }

  /// Choix d'un épisode dans la liste : la liste se referme et l'épisode se lit
  void _pick(int n) {
    if (n < 0 || n >= _eps.length || !mounted) return;
    setState(() {
      _listOpen = false;
      _i = n;
    });
    _open();
  }

  Widget _episodePanel(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.5;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: height,
      child: GestureDetector(
        onTap:
            () {}, // un toucher dans la liste ne doit pas mettre la vidéo en pause
        child: Material(
          color: const Color(0xF2120B1F),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 6, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Saison · ${_eps.length} épisode${_eps.length > 1 ? 's' : ''}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _listOpen = false),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: _eps.length,
                  itemBuilder: (context, n) {
                    final e = _eps[n];
                    final current = n == _i;
                    final thumb = absoluteMediaUrl(
                      '${e['thumbnail_path'] ?? ''}',
                    );
                    final seconds =
                        int.tryParse('${e['duration_seconds'] ?? 0}') ?? 0;
                    return ListTile(
                      selected: current,
                      selectedTileColor: ReemColors.primary.withOpacity(0.25),
                      onTap: () => _pick(n),
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 44,
                          height: 58,
                          child: thumb != null
                              ? Image.network(
                                  thumb,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => ColoredBox(
                                    color: Colors.white12,
                                    child: Center(
                                      child: Text(
                                        '${n + 1}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : ColoredBox(
                                  color: Colors.white12,
                                  child: Center(
                                    child: Text(
                                      '${n + 1}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ),
                      title: Text(
                        '${e['title'] ?? 'Épisode ${n + 1}'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: current ? Colors.white : Colors.white70,
                          fontWeight: current
                              ? FontWeight.w900
                              : FontWeight.w600,
                        ),
                      ),
                      subtitle: seconds > 0
                          ? Text(
                              _fmt(seconds),
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 12,
                              ),
                            )
                          : null,
                      trailing: e['locked'] == true
                          ? const Icon(
                              Icons.lock_rounded,
                              color: ReemColors.gold,
                              size: 20,
                            )
                          : (current
                                ? const Icon(
                                    Icons.play_arrow_rounded,
                                    color: ReemColors.primary,
                                  )
                                : null),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _doneSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  // Écran « épisode verrouillé » : une carte claire au centre, avec le prix et le bouton pour débloquer
  Widget _lockedCard(Map<String, dynamic> ep) {
    final thumb = absoluteMediaUrl('${ep['thumbnail_path'] ?? ''}');
    final number = _i + 1;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (thumb != null)
          ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Image.network(
              thumb,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        const ColoredBox(color: Color(0xE60B0714)),
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 80),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Container(
                padding: const EdgeInsets.fromLTRB(22, 26, 22, 18),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1230),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: Colors.white12),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: ReemColors.gold.withOpacity(0.16),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.lock_rounded,
                        color: ReemColors.gold,
                        size: 32,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Épisode $number',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${ep['title'] ?? 'Épisode $number'}',
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Débloque la saison complète pour regarder les ${_eps.length} épisodes à la suite.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white10,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.monetization_on_rounded,
                            color: ReemColors.gold,
                            size: 20,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${widget.price} pièces',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: ReemColors.gradient,
                          borderRadius: BorderRadius.circular(26),
                        ),
                        child: ElevatedButton.icon(
                          onPressed: _unlock,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            shadowColor: Colors.transparent,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(26),
                            ),
                          ),
                          icon: const Icon(Icons.lock_open_rounded),
                          label: const Text(
                            'Débloquer la saison',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () => setState(() => _listOpen = true),
                      child: const Text(
                        'Voir la liste des épisodes',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _roundButton(IconData icon, VoidCallback onTap, {String? tooltip}) {
    return Tooltip(
      message: tooltip ?? '',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(
            color: Color(0x66000000),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ep = _eps[_i];
    final wide = MediaQuery.sizeOf(context).width >= 768;
    final authorPhoto = absoluteMediaUrl(widget.authorPhoto ?? '');
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _player.playOrPause(),
        onVerticalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v < -200) _go(1);
          if (v > 200) _go(-1);
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Téléphone : la vidéo remplit l'écran ; grand écran : format vertical centré
            if (wide)
              Center(
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: Video(
                    controller: _video,
                    fit: BoxFit.cover,
                    controls: NoVideoControls,
                  ),
                ),
              )
            else
              Video(
                controller: _video,
                fit: BoxFit.cover,
                controls: NoVideoControls,
              ),
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x99000000),
                      Color(0x00000000),
                      Color(0x00000000),
                      Color(0xB3000000),
                    ],
                    stops: [0, 0.18, 0.62, 1],
                  ),
                ),
              ),
            ),
            if (_locked) _lockedCard(ep),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                    child: Row(
                      children: [
                        _roundButton(
                          Icons.arrow_back_rounded,
                          () => Navigator.pop(context),
                          tooltip: 'Retour',
                        ),
                        const SizedBox(width: 10),
                        if (authorPhoto != null) ...[
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: Colors.white24,
                            backgroundImage: NetworkImage(authorPhoto),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                  shadows: reemTextShadow,
                                ),
                              ),
                              Text(
                                'Épisode ${_i + 1} sur ${_eps.length}',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  shadows: reemTextShadow,
                                ),
                              ),
                              if ((widget.authorName ?? '').trim().isNotEmpty)
                                Text(widget.authorName!, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white60, fontSize: 11)),
                            ],
                          ),
                        ),
                        _roundButton(
                          Icons.view_list_rounded,
                          () => setState(() => _listOpen = !_listOpen),
                          tooltip: 'Épisodes',
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  // Titre de l'épisode en bas à gauche, comme les autres vidéos
                  if (!_locked)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(16, 0, wide ? 16 : 80, 34),
                        child: IgnorePointer(
                          child: Text(
                            '${ep['title'] ?? 'Épisode ${_i + 1}'}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              shadows: reemTextShadow,
                            ),
                          ),
                        ),
                      ),
                    ),
                  // Précédent / suivant : seulement sur grand écran. Sur téléphone on fait défiler vers le haut / le bas.
                  if (wide)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 30),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            iconSize: 34,
                            onPressed: _i > 0 ? () => _go(-1) : null,
                            icon: const Icon(
                              Icons.skip_previous_rounded,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 24),
                          IconButton(
                            iconSize: 34,
                            onPressed: _i < _eps.length - 1
                                ? () => _go(1)
                                : null,
                            icon: const Icon(
                              Icons.skip_next_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            // Même barre d'avancement que les autres vidéos : on peut avancer / reculer dans l'épisode
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(context).bottom,
              child: SmoothProgressBar(player: _player),
            ),
            if (_listOpen) _episodePanel(context),
          ],
        ),
      ),
    );
  }
}
