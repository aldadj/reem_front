import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/music_models.dart';
import '../models/picked_sound.dart';
import '../services/music_library_service.dart';
import '../services/music_preview_player.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';
import 'dart:math' as math;
import '../services/pending_sound.dart';
import 'upload_screen.dart';

class _Category {
  const _Category(this.label, this.endpoint, {this.genre, this.needsAuth = false});

  final String label;
  final String endpoint;
  final String? genre;
  final bool needsAuth;
}

/// REEM MUSIC : la bibliothèque musicale (recherche, catégories, écoute, favoris, « Utiliser »).
class ReemMusicScreen extends StatefulWidget {
  const ReemMusicScreen({super.key, this.toCamera = false});

  /// true : « Utiliser » ouvre directement la caméra avec le son (sans autre fenêtre)
  final bool toCamera;

  @override
  State<ReemMusicScreen> createState() => _ReemMusicScreenState();
}

class _ReemMusicScreenState extends State<ReemMusicScreen> with WidgetsBindingObserver {
  final MusicLibraryService _service = MusicLibraryService();
  final MusicPreview _preview = MusicPreview.instance;
  final TextEditingController _search = TextEditingController();
  final ScrollController _scroll = ScrollController();
  Timer? _debounce;

  List<_Category> _cats = const [
    _Category('Pour toi', 'for-you'),
    _Category('Tendances', 'trending'),
    _Category('Populaires', 'popular'),
    _Category('Nouveautés', 'new-releases'),
    _Category('Favoris', 'favorites', needsAuth: true),
  ];
  int _catIndex = 0;
  String _query = '';

  List<ReemTrack> _tracks = [];
  int _page = 1;
  bool _hasMore = false;
  bool _loading = true;
  bool _preparing = false;
  bool _loadingMore = false;
  String? _error;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    _loadGenres();
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _scroll.dispose();
    _search.dispose();
    // En quittant la bibliothèque, plus aucun son ne doit continuer
    _preview.release();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _preview.stop();
  }

  Future<void> _loadGenres() async {
    try {
      final genres = await _service.genres();
      if (!mounted || genres.isEmpty) return;
      setState(() {
        _cats = [
          ..._cats.where((c) => c.genre == null && !c.needsAuth),
          for (final g in genres) _Category(g.name, 'popular', genre: g.slug),
          ..._cats.where((c) => c.needsAuth),
        ];
      });
    } catch (_) {
      // les catégories de base suffisent
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400 && _hasMore && !_loadingMore && !_loading) {
      _load(reset: false);
    }
  }

  Future<void> _load({bool reset = true}) async {
    final cat = _cats[_catIndex];
    final searching = _query.length >= 2;
    if (!searching && cat.needsAuth && !SessionManager().isAuthenticated) {
      setState(() {
        _tracks = [];
        _loading = false;
        _hasMore = false;
        _error = 'Connecte-toi pour retrouver tes favoris.';
      });
      return;
    }
    final id = ++_requestId;
    setState(() {
      if (reset) {
        _loading = true;
        _error = null;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final page = reset ? 1 : _page + 1;
      final result = searching
          ? await _service.list('search', page: page, query: _query)
          : await _service.list(cat.endpoint, page: page, genre: cat.genre);
      if (!mounted || id != _requestId) return;
      setState(() {
        _tracks = reset ? result.items : [..._tracks, ...result.items];
        _page = page;
        _hasMore = result.hasMore;
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _selectCategory(int index) {
    if (index == _catIndex && _query.isEmpty) return;
    _search.clear();
    FocusScope.of(context).unfocus();
    _preview.stop();
    setState(() {
      _catIndex = index;
      _query = '';
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load();
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      final q = value.trim();
      if (q == _query) return;
      if (q.length == 1) return; // 2 lettres minimum
      setState(() => _query = q);
      _load();
    });
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
  }

  Future<void> _togglePreview(int index) async {
    final track = _tracks[index];
    if (_preview.currentId.value == track.id) {
      if (_preview.playing.value) {
        await _preview.pause();
      } else {
        await _preview.resume();
      }
      return;
    }
    HapticFeedback.selectionClick();
    try {
      // Extrait de 30 secondes : pas besoin de télécharger tout le morceau
      await _preview.play(track, endMs: 30000);
      // Préchargement : le lien du morceau suivant est demandé d'avance
      if (index + 1 < _tracks.length) {
        _service.previewUrl(_tracks[index + 1].id).catchError((_) => '');
      }
    } on MusicException catch (e) {
      _message(e.message);
      if (e.gone) _removeTrack(track.id);
    } catch (_) {
      _message("Impossible d'écouter ce son.");
    }
  }

  void _removeTrack(int id) {
    if (!mounted) return;
    setState(() => _tracks.removeWhere((t) => t.id == id));
  }

  Future<void> _toggleFavorite(ReemTrack track) async {
    final wanted = !track.isFavorite;
    setState(() => track.isFavorite = wanted);
    HapticFeedback.lightImpact();
    try {
      await _service.setFavorite(track, wanted);
      if (!wanted && _cats[_catIndex].endpoint == 'favorites' && _query.isEmpty) _removeTrack(track.id);
    } on MusicException catch (e) {
      if (!mounted) return;
      setState(() => track.isFavorite = !wanted);
      _message(e.message);
    }
  }

  Future<void> _use(ReemTrack track) async {
    if (_preparing) return;
    await _preview.stop();
    if (!mounted) return;
    setState(() => _preparing = true);
    try {
      final bytes = await _service.downloadAudio(track);
      if (!mounted) return;
      final total = track.duration > 0 ? track.duration : 30;
      final clip = math.min(60, math.min(total, track.maxClipSeconds ?? 60));
      final sound = PickedSound(
        bytes: bytes,
        fileName: 'reem_son_${track.id}.mp3',
        title: '${track.title} · ${track.artistName}',
        trackId: track.id,
        artistName: track.artistName,
        coverUrl: track.cover,
        startMs: 0,
        endMs: clip * 1000,
        durationMs: total * 1000,
        waveform: track.waveform,
      );
      if (widget.toCamera) {
        PendingSound.set(sound);
        Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const UploadScreen()));
      } else {
        Navigator.of(context).pop(sound);
      }
    } on MusicException catch (e) {
      if (!mounted) return;
      setState(() => _preparing = false);
      _message(e.message);
    }
  }

  Future<void> _importFromDevice() async {
    await _preview.stop();
    final result = await FilePicker.platform.pickFiles(type: FileType.audio, withData: true);
    if (!mounted || result == null) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      _message('Impossible de lire ce fichier audio.');
      return;
    }
    Navigator.of(context).pop(PickedSound(bytes: bytes, fileName: file.name, title: file.name));
  }

  // ---------------------------------------------------------------- interface

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ReemTheme.dark(),
      child: Scaffold(
        backgroundColor: const Color(0xFF06030F),
        body: Stack(
          children: [
            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    children: [
                      _header(),
                      _searchField(),
                      _chips(),
                      Expanded(child: _body()),
                    ],
                  ),
                ),
              ),
            ),
            if (_preparing)
              Positioned.fill(
                child: Container(
                  color: Colors.black54,
                  alignment: Alignment.center,
                  child: const Column(mainAxisSize: MainAxisSize.min, children: [
                    CircularProgressIndicator(color: Colors.white),
                    SizedBox(height: 14),
                    Text('Préparation du son…', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 26),
            tooltip: 'Fermer',
          ),
          Expanded(
            child: Center(
              child: ShaderMask(
                shaderCallback: (rect) => ReemColors.gradient.createShader(rect),
                child: const Text(
                  'REEM MUSIC',
                  style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 1.4),
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: _importFromDevice,
            icon: const Icon(Icons.folder_open_rounded, color: Colors.white70, size: 24),
            tooltip: 'Mon appareil',
          ),
        ],
      ),
    );
  }

  Widget _searchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: _search,
        onChanged: _onSearchChanged,
        textInputAction: TextInputAction.search,
        onSubmitted: (v) {
          _debounce?.cancel();
          final q = v.trim();
          if (q.length >= 2 && q != _query) {
            setState(() => _query = q);
            _load();
          }
        },
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          hintText: 'Rechercher parmi des milliers de sons…',
          hintStyle: const TextStyle(color: ReemColors.textMuted),
          prefixIcon: const Icon(Icons.search_rounded, color: ReemColors.textMuted),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, color: ReemColors.textMuted, size: 20),
                  onPressed: () {
                    _search.clear();
                    setState(() => _query = '');
                    _load();
                  },
                ),
          filled: true,
          fillColor: ReemColors.surfaceHigh,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        ),
      ),
    );
  }

  Widget _chips() {
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        itemCount: _cats.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final selected = i == _catIndex && _query.isEmpty;
          return GestureDetector(
            onTap: () => _selectCategory(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                gradient: selected ? ReemColors.gradient : null,
                color: selected ? null : ReemColors.surfaceHigh,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                _cats[i].label,
                style: TextStyle(
                  color: selected ? Colors.white : Colors.white70,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  fontSize: 13.5,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator(color: ReemColors.primary));
    if (_error != null) {
      final needsLogin = _error!.startsWith('Connecte-toi');
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(needsLogin ? Icons.favorite_border_rounded : Icons.cloud_off_rounded, color: Colors.white38, size: 42),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.4)),
              if (!needsLogin) ...[
                const SizedBox(height: 14),
                OutlinedButton(onPressed: _load, child: const Text('Réessayer')),
              ],
            ],
          ),
        ),
      );
    }
    if (_tracks.isEmpty) {
      final text = _query.isNotEmpty
          ? 'Aucun son trouvé pour « $_query ».'
          : _cats[_catIndex].endpoint == 'favorites'
              ? 'Tu n\'as pas encore de favoris.\nAppuie sur le cœur d\'un son pour le retrouver ici.'
              : 'Aucun son dans cette catégorie pour le moment.\nDes artistes arrivent bientôt.';
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.music_off_rounded, color: Colors.white38, size: 42),
              const SizedBox(height: 12),
              Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.4)),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      color: ReemColors.primary,
      onRefresh: () => _load(),
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
        itemCount: _tracks.length + (_loadingMore ? 1 : 0),
        itemBuilder: (context, i) {
          if (i >= _tracks.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: ReemColors.primary))),
            );
          }
          return _TrackTile(
            track: _tracks[i],
            preview: _preview,
            onPlay: () => _togglePreview(i),
            onFavorite: () => _toggleFavorite(_tracks[i]),
            onUse: () => _use(_tracks[i]),
          );
        },
      ),
    );
  }
}

class _TrackTile extends StatelessWidget {
  const _TrackTile({
    required this.track,
    required this.preview,
    required this.onPlay,
    required this.onFavorite,
    required this.onUse,
  });

  final ReemTrack track;
  final MusicPreview preview;
  final VoidCallback onPlay;
  final VoidCallback onFavorite;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) {
    final subtitle = [
      track.artistName,
      track.durationLabel,
      if (track.usageLabel != null) track.usageLabel!,
    ].join(' · ');

    return ValueListenableBuilder<int?>(
      valueListenable: preview.currentId,
      builder: (context, current, _) {
        final isCurrent = current == track.id;
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          decoration: BoxDecoration(
            color: isCurrent ? ReemColors.primary.withValues(alpha: 0.14) : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: onPlay,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        _Cover(url: track.cover, size: 56),
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(12)),
                          child: isCurrent
                              ? ValueListenableBuilder<bool>(
                                  valueListenable: preview.loading,
                                  builder: (context, loading, _) => loading
                                      ? const Padding(
                                          padding: EdgeInsets.all(16),
                                          child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                                        )
                                      : ValueListenableBuilder<bool>(
                                          valueListenable: preview.playing,
                                          builder: (context, playing, _) => Icon(
                                            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                            color: Colors.white,
                                            size: 30,
                                          ),
                                        ),
                                )
                              : const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: ReemColors.textMuted, fontSize: 12.5),
                              ),
                            ),
                            if (track.artistVerified) ...[
                              const SizedBox(width: 4),
                              const Icon(Icons.verified_rounded, color: ReemColors.primary, size: 14),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onFavorite,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      track.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      color: track.isFavorite ? ReemColors.like : Colors.white54,
                      size: 22,
                    ),
                    tooltip: 'Favori',
                  ),
                  GestureDetector(
                    onTap: onUse,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(18)),
                      child: const Text('Utiliser', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                    ),
                  ),
                ],
              ),
              if (isCurrent)
                Padding(
                  padding: const EdgeInsets.fromLTRB(68, 8, 6, 0),
                  child: ValueListenableBuilder<Duration>(
                    valueListenable: preview.position,
                    builder: (context, pos, _) {
                      final total = track.duration > 0 && track.duration < 30 ? track.duration * 1000 : 30000;
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: (pos.inMilliseconds / total).clamp(0.0, 1.0).toDouble(),
                          minHeight: 3,
                          color: ReemColors.accent,
                          backgroundColor: Colors.white12,
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Pochette : chargement progressif (fondu) et image de remplacement si elle est absente.
class _Cover extends StatelessWidget {
  const _Cover({required this.url, required this.size});

  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      color: ReemColors.surfaceHigh,
      child: const Icon(Icons.music_note_rounded, color: Colors.white38),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: size,
        height: size,
        child: url.isEmpty
            ? placeholder
            : Image.network(
                url,
                fit: BoxFit.cover,
                cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                gaplessPlayback: true,
                frameBuilder: (context, child, frame, sync) => sync
                    ? child
                    : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 250), child: child),
                errorBuilder: (_, __, ___) => placeholder,
              ),
      ),
    );
  }
}
