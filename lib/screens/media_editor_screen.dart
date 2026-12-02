import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../services/blob_url_stub.dart' if (dart.library.js_interop) '../services/blob_url_web.dart';
import '../services/compose_client.dart';
import '../services/reem_filters.dart';
import '../services/session_manager.dart';
import '../services/story_service.dart';
import '../services/video_edit_service.dart';
import '../services/web_media.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import 'publish_screen.dart';
import 'web_publish_screen.dart';

/// Un morceau de la ligne de montage (vidéo ou photo).
class _Clip {
  _Clip({
    required this.id,
    required this.path,
    required this.isImage,
    required this.sourceMs,
    required this.startMs,
    required this.endMs,
    this.thumb,
    this.aspect,
    this.bytes,
    this.url,
  });

  final int id;
  final String path;
  final bool isImage;
  double sourceMs; // durée du fichier d'origine (photo : durée maximale)
  double startMs;
  double endMs;
  String? thumb;
  double? aspect;
  final Uint8List? bytes; // navigateur : contenu du fichier
  final String? url; // navigateur : adresse blob: pour la lecture

  double get lengthMs => endMs - startMs;
}

/// Éditeur façon TikTok / CapCut : aperçu, ligne de clips (couper, déplacer, supprimer, ajouter),
/// filtres, recadrage, musique. « Suivant » mène au formulaire de publication.
class MediaEditorScreen extends StatefulWidget {
  const MediaEditorScreen({super.key, this.mediaPaths = const [], this.webMedia = const []});

  final List<String> mediaPaths; // application : chemins de fichiers
  final List<WebMedia> webMedia; // navigateur : fichiers en mémoire

  @override
  State<MediaEditorScreen> createState() => _MediaEditorScreenState();
}

class _MediaEditorScreenState extends State<MediaEditorScreen> {
  static const double _photoDefaultMs = 3000;
  static const double _photoMaxMs = 10000;
  static const double _minClipMs = 500;

  final VideoEditService _service = VideoEditService();
  final SessionManager _session = SessionManager();

  late final Player _player;
  late final VideoController _controller;
  final List<StreamSubscription> _subs = [];

  final List<_Clip> _clips = [];
  int _sel = 0;
  int _nextId = 1;

  bool _loading = true;
  bool _adding = false;
  bool _saving = false;
  bool _playing = false;
  bool _restartingLoop = false;

  int _filterIndex = 0;
  String _filterGroup = 'Tous';
  bool _cropFill = false;
  double _zoom = 1.0;
  double _panX = 0.0;
  double _panY = 0.0;
  double _gestureZoom = 1.0;
  bool _muted = false;
  String? _musicPath;
  WebMedia? _musicWeb; // navigateur : fichier audio en mémoire
  final List<String> _blobUrls = [];

  ReemFilter get _filter => ReemFilters.all[_filterIndex];
  _Clip? get _clip => _clips.isEmpty ? null : _clips[_sel.clamp(0, _clips.length - 1)];
  double get _totalMs => _clips.fold(0.0, (sum, c) => sum + c.lengthMs);

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);
    _subs.add(_player.stream.playing.listen((v) {
      if (mounted) setState(() => _playing = v);
    }));
    _subs.add(_player.stream.position.listen(_onPosition));
    _subs.add(_player.stream.width.listen((_) => _syncAspectFromPlayer()));
    _subs.add(_player.stream.height.listen((_) => _syncAspectFromPlayer()));
    if (kIsWeb) _subs.add(_player.stream.duration.listen(_onDuration));
    _loadInitial();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    for (final url in _blobUrls) {
      revokeBlobUrl(url);
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // CHARGEMENT DES CLIPS
  // ---------------------------------------------------------------------------

  Future<_Clip?> _makeClip(String path) async {
    if (!File(path).existsSync()) return null;
    final isImage = VideoEditService.isImagePath(path);
    var sourceMs = _photoMaxMs;
    if (!isImage) {
      try {
        sourceMs = (await _service.getDuration(path)).inMilliseconds.toDouble();
      } catch (_) {
        return null;
      }
    }
    final aspect = await _service.aspectRatio(path);
    final thumb = await _service.thumbnail(path);
    return _Clip(
      id: _nextId++,
      path: path,
      isImage: isImage,
      sourceMs: sourceMs,
      startMs: 0,
      endMs: isImage ? _photoDefaultMs : sourceMs,
      thumb: thumb,
      aspect: aspect,
    );
  }

  // Navigateur : durée et format lus depuis un lecteur temporaire
  Future<(double, double?)> _probeWeb(String url) async {
    final probe = Player();
    try {
      await probe.open(Media(url), play: false);
      final d = await probe.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 10));
      try {
        await probe.stream.width.firstWhere((w) => (w ?? 0) > 0).timeout(const Duration(seconds: 2));
      } catch (_) {}
      final w = probe.state.width;
      final h = probe.state.height;
      final aspect = (w != null && h != null && w > 0 && h > 0) ? w / h : null;
      return (d.inMilliseconds.toDouble(), aspect);
    } catch (_) {
      // Durée corrigée dès que le clip est lu dans l'aperçu
      return (30000.0, null);
    } finally {
      await probe.dispose();
    }
  }

  Future<_Clip?> _makeWebClip(WebMedia media) async {
    final isImage = media.isImage;
    final url = createBlobUrl(media.bytes, media.mime);
    if (url.isEmpty) return null;
    _blobUrls.add(url);

    var sourceMs = _photoMaxMs;
    double? aspect;
    if (isImage) {
      try {
        final image = await decodeImageFromList(media.bytes);
        aspect = image.width / image.height;
        image.dispose();
      } catch (_) {
        return null;
      }
    } else {
      final info = await _probeWeb(url);
      sourceMs = info.$1;
      aspect = info.$2;
    }
    return _Clip(
      id: _nextId++,
      path: media.name,
      isImage: isImage,
      sourceMs: sourceMs,
      startMs: 0,
      endMs: isImage ? _photoDefaultMs : sourceMs,
      aspect: aspect,
      bytes: media.bytes,
      url: url,
    );
  }

  // Navigateur : la vraie durée n'est connue qu'à la lecture, on corrige alors le clip
  void _onDuration(Duration d) {
    final clip = _clip;
    if (!mounted || clip == null || clip.isImage || d <= Duration.zero) return;
    final ms = d.inMilliseconds.toDouble();
    if ((clip.sourceMs - ms).abs() < 400) return;
    setState(() {
      final wasFull = clip.endMs >= clip.sourceMs - 1;
      clip.sourceMs = ms;
      if (wasFull || clip.endMs > ms) clip.endMs = ms;
      if (clip.startMs >= clip.endMs) clip.startMs = 0;
    });
  }

  Future<void> _loadInitial() async {
    final made = <_Clip>[];
    for (final media in widget.webMedia) {
      final clip = await _makeWebClip(media);
      if (clip != null) made.add(clip);
    }
    for (final path in widget.mediaPaths) {
      final clip = await _makeClip(path);
      if (clip != null) made.add(clip);
    }
    if (!mounted) return;
    if (made.isEmpty) {
      _toast('Impossible de lire ce média.');
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _clips.addAll(made);
      _loading = false;
    });
    await _selectClip(0);
  }

  Future<void> _addMedia() async {
    if (_adding || _saving) return;
    final result = await FilePicker.platform.pickFiles(type: FileType.media, allowMultiple: true, withData: kIsWeb);
    if (!mounted || result == null) return;

    setState(() => _adding = true);
    final firstNew = _clips.length;
    var added = 0;
    for (final file in result.files) {
      _Clip? clip;
      if (kIsWeb) {
        final bytes = file.bytes;
        if (bytes == null || bytes.isEmpty) continue;
        clip = await _makeWebClip(WebMedia(bytes, file.name));
      } else {
        final path = file.path;
        if (path == null) continue;
        clip = await _makeClip(path);
      }
      final ready = clip;
      if (ready != null && mounted) {
        setState(() => _clips.add(ready));
        added++;
      }
    }
    if (!mounted) return;
    setState(() => _adding = false);
    if (added == 0) {
      _toast('Format non pris en charge.');
    } else {
      await _selectClip(firstNew);
    }
  }

  Future<void> _selectClip(int index) async {
    if (index < 0 || index >= _clips.length) return;
    setState(() => _sel = index);
    final clip = _clips[index];
    if (clip.isImage) {
      await _player.pause();
      return;
    }
    final source = (kIsWeb && clip.url != null) ? clip.url! : Uri.file(clip.path).toString();
    await _player.open(Media(source), play: false);
    await _player.setPlaylistMode(PlaylistMode.single);
    await _player.setVolume(_muted ? 0 : 100);
    await _player.seek(Duration(milliseconds: clip.startMs.round()));
    await _player.play();
  }

  Future<void> _removeClip(int index) async {
    if (_clips.length <= 1) {
      _toast('Il faut garder au moins un clip.');
      return;
    }
    final selectedId = _clip?.id;
    setState(() => _clips.removeAt(index));
    final newIndex = _clips.indexWhere((c) => c.id == selectedId);
    await _selectClip(newIndex >= 0 ? newIndex : (index - 1).clamp(0, _clips.length - 1));
  }

  void _onReorder(int oldIndex, int newIndex) {
    final selectedId = _clip?.id;
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      final moved = _clips.removeAt(oldIndex);
      _clips.insert(newIndex, moved);
      final i = _clips.indexWhere((c) => c.id == selectedId);
      if (i >= 0) _sel = i;
    });
  }

  void _onPosition(Duration position) {
    final clip = _clip;
    if (!mounted || clip == null || clip.isImage || _restartingLoop) return;
    if (_player.state.playing && position.inMilliseconds >= clip.endMs) {
      _restartingLoop = true;
      _player
          .seek(Duration(milliseconds: clip.startMs.round()))
          .whenComplete(() => _restartingLoop = false);
    }
  }

  void _syncAspectFromPlayer() {
    final clip = _clip;
    final w = _player.state.width;
    final h = _player.state.height;
    if (clip == null || clip.isImage || w == null || h == null || w <= 0 || h <= 0) return;
    final aspect = w / h;
    if (clip.aspect == null || (clip.aspect! - aspect).abs() > 0.01) {
      if (mounted) setState(() => clip.aspect = aspect);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  String _fmt(double ms) {
    final seconds = ms / 1000;
    if (seconds < 60) return '${seconds.toStringAsFixed(1)} s';
    final m = seconds ~/ 60;
    final s = (seconds % 60).round().toString().padLeft(2, '0');
    return '$m:$s';
  }

  // ---------------------------------------------------------------------------
  // MUSIQUE
  // ---------------------------------------------------------------------------

  Future<void> _pickMusic() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.audio, withData: true);
    if (!mounted || result == null) return;
    final file = result.files.single;
    if (kIsWeb) {
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        _toast('Impossible de lire ce fichier audio.');
        return;
      }
      setState(() {
        _musicWeb = WebMedia(bytes, file.name);
        _musicPath = file.name;
      });
      return;
    }
    var path = file.path;
    if (path == null || !File(path).existsSync()) {
      final bytes = file.bytes;
      if (bytes != null && bytes.isNotEmpty) {
        final dir = await getTemporaryDirectory();
        path = '${dir.path}${Platform.pathSeparator}reem_music_${DateTime.now().microsecondsSinceEpoch}.${file.extension ?? 'audio'}';
        await File(path).writeAsBytes(bytes, flush: true);
      }
    }
    if (path == null || !File(path).existsSync()) {
      _toast('Impossible de lire ce fichier audio.');
      return;
    }
    setState(() => _musicPath = path);
  }

  String _baseName(String path) => path.split('\\').last.split('/').last;

  // ---------------------------------------------------------------------------
  // RENDU
  // ---------------------------------------------------------------------------

  Future<String?> _render() async {
    setState(() => _saving = true);
    try {
      await _player.pause();
      return await _service.renderTimeline(
        clips: [
          for (final c in _clips)
            ClipSpec(path: c.path, isImage: c.isImage, startMs: c.startMs, endMs: c.endMs),
        ],
        muteOriginal: _muted,
        filter: _filter,
        musicPath: _musicPath,
        cropFill: _cropFill,
        zoom: _zoom,
        panX: _panX,
        panY: _panY,
      );
    } catch (e) {
      _toast('Impossible de préparer la vidéo : $e');
      return null;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // Navigateur : le serveur fait le montage (ffmpeg) et renvoie la vidéo finale
  Future<Uint8List?> _renderWeb() async {
    setState(() => _saving = true);
    _toast('Montage en cours sur le serveur… ça peut prendre un peu de temps.');
    try {
      await _player.pause();
      return await ComposeClient().compose(
        clips: [
          for (final c in _clips)
            ComposeClip(media: WebMedia(c.bytes!, c.path), startMs: c.startMs, endMs: c.endMs),
        ],
        mute: _muted,
        filter: _filter,
        cropFill: _cropFill,
        zoom: _zoom,
        panX: _panX,
        panY: _panY,
        music: _musicWeb,
      );
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return null;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _next() async {
    if (_saving || _loading) return;
    if (kIsWeb) {
      final bytes = await _renderWeb();
      if (bytes == null || !mounted) return;
      final posted = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => WebPublishScreen(
            videoBytes: bytes,
            fileName: 'reem_${DateTime.now().millisecondsSinceEpoch}.mp4',
            startAtForm: true,
          ),
        ),
      );
      if (!mounted) return;
      if (posted == true) {
        Navigator.of(context).pop(true);
      } else {
        _selectClip(_sel);
      }
      return;
    }
    final out = await _render();
    if (out == null || !mounted) return;
    final posted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => PublishScreen(videoPath: out, finalReady: true)),
    );
    if (!mounted) return;
    if (posted == true) {
      Navigator.of(context).pop(true);
    } else {
      _selectClip(_sel);
    }
  }

  Future<void> _postAsStory() async {
    if (_saving || _loading) return;
    if (_totalMs > 30000) {
      _toast('Une story dure 30 s maximum : raccourcis tes clips (durée actuelle ${_fmt(_totalMs)}).');
      return;
    }
    String? error;
    if (kIsWeb) {
      final bytes = await _renderWeb();
      if (bytes == null || !mounted) return;
      setState(() => _saving = true);
      error = await StoryService().create(bytes: bytes, fileName: 'story_${DateTime.now().millisecondsSinceEpoch}.mp4');
    } else {
      final out = await _render();
      if (out == null || !mounted) return;
      setState(() => _saving = true);
      error = await StoryService().create(path: out);
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (error == null) {
      _toast('Story publiée !');
      Navigator.of(context).pop(true);
    } else {
      _toast(error);
    }
  }

  // ---------------------------------------------------------------------------
  // INTERFACE
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ReemTheme.dark(),
      child: Scaffold(
        backgroundColor: const Color(0xFF06030F),
        body: SafeArea(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: ReemColors.primary))
              : Column(
                  children: [
                    _topBar(),
                    Expanded(child: _previewArea()),
                    _timeline(),
                    _bottomBar(),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _roundButton(IconData icon, VoidCallback onTap, {bool active = false}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: active ? ReemColors.primary.withValues(alpha: 0.85) : Colors.black45,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }

  Widget _topBar() {
    final musicLabel = _musicPath == null ? 'Ajouter un son' : _baseName(_musicPath!);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Row(
        children: [
          _roundButton(Icons.arrow_back_ios_new_rounded, () => Navigator.of(context).pop()),
          Expanded(
            child: Center(
              child: GestureDetector(
                onTap: _pickMusic,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 220),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.music_note_rounded, color: ReemColors.accent, size: 18),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          musicLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14.5),
                        ),
                      ),
                      if (_musicPath != null) ...[
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () => setState(() {
                            _musicPath = null;
                            _musicWeb = null;
                          }),
                          child: const Icon(Icons.close_rounded, color: Colors.white70, size: 17),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          _roundButton(
            _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            () {
              setState(() => _muted = !_muted);
              _player.setVolume(_muted ? 0 : 100);
            },
            active: _muted,
          ),
        ],
      ),
    );
  }

  Widget _sideTool(IconData icon, String label, VoidCallback onTap, {bool active = false}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700, shadows: reemTextShadow),
            ),
            const SizedBox(width: 10),
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: active ? ReemColors.primary : Colors.black45,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white24),
              ),
              child: Icon(icon, color: Colors.white, size: 21),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewArea() {
    return LayoutBuilder(
      builder: (context, box) {
        final h = (box.maxHeight - 8).clamp(120.0, double.infinity);
        final frameH = h < (box.maxWidth - 16) * 16 / 9 ? h : (box.maxWidth - 16) * 16 / 9;
        final frameW = frameH * 9 / 16;

        return Stack(
          children: [
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: Container(
                  width: frameW,
                  height: frameH,
                  color: Colors.black,
                  child: _frameContent(frameW, frameH),
                ),
              ),
            ),
            Positioned(
              right: 12,
              top: 6,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _sideTool(Icons.content_cut_rounded, 'Couper', _showTrimSheet),
                  _sideTool(Icons.crop_rotate_rounded, 'Recadrer', _showCropSheet, active: _cropFill),
                  _sideTool(Icons.auto_awesome_rounded, 'Filtres', _showFiltersSheet, active: _filterIndex != 0),
                  _sideTool(Icons.library_music_rounded, 'Musique', _pickMusic, active: _musicPath != null),
                ],
              ),
            ),
            Positioned(
              left: 14,
              top: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                child: Text(
                  'Total ${_fmt(_totalMs)}',
                  style: TextStyle(
                    color: _totalMs > 60000 ? ReemColors.accent : Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Contenu du cadre 9:16 : exactement ce qui sera publié (filtre, recadrage).
  Widget _frameContent(double w, double h) {
    final clip = _clip;
    if (clip == null) return const SizedBox.shrink();

    final Widget media = clip.isImage
        ? (clip.bytes != null
            ? Image.memory(clip.bytes!, fit: BoxFit.fill, errorBuilder: (_, __, ___) => const SizedBox.shrink())
            : Image.file(File(clip.path), fit: BoxFit.fill, errorBuilder: (_, __, ___) => const SizedBox.shrink()))
        : Video(controller: _controller, controls: NoVideoControls, fit: BoxFit.fill);

    final aspect = clip.aspect ?? (9 / 16);
    final frameAspect = w / h;

    late final Widget layout;
    double extraX = 0, extraY = 0;
    if (!_cropFill) {
      final cw = aspect > frameAspect ? w : h * aspect;
      final ch = aspect > frameAspect ? w / aspect : h;
      layout = Center(child: SizedBox(width: cw, height: ch, child: media));
    } else {
      final cw = aspect > frameAspect ? h * aspect : w;
      final ch = aspect > frameAspect ? h : w / aspect;
      final zw = cw * _zoom;
      final zh = ch * _zoom;
      extraX = (zw - w) / 2;
      extraY = (zh - h) / 2;
      layout = ClipRect(
        child: OverflowBox(
          maxWidth: zw,
          maxHeight: zh,
          child: Transform.translate(
            offset: Offset(-extraX * _panX, -extraY * _panY),
            child: SizedBox(width: zw, height: zh, child: media),
          ),
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (clip.isImage) return;
        _playing ? _player.pause() : _player.play();
      },
      onScaleStart: (_) => _gestureZoom = _zoom,
      onScaleUpdate: (d) {
        if (!_cropFill) return;
        setState(() {
          _zoom = (_gestureZoom * d.scale).clamp(1.0, 4.0);
          if (extraX > 1) _panX = (_panX - d.focalPointDelta.dx / extraX).clamp(-1.0, 1.0);
          if (extraY > 1) _panY = (_panY - d.focalPointDelta.dy / extraY).clamp(-1.0, 1.0);
        });
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColorFiltered(colorFilter: _filter.colorFilter, child: layout),
          if (!clip.isImage && !_playing)
            IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 40),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---- Ligne de clips ----

  Widget _timeline() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Text(
              '${_clips.length} clip${_clips.length > 1 ? 's' : ''} · maintiens pour déplacer',
              style: const TextStyle(color: ReemColors.textMuted, fontSize: 11.5),
            ),
          ),
          SizedBox(
            height: 84,
            child: Row(
              children: [
                Expanded(
                  child: ReorderableListView.builder(
                    scrollDirection: Axis.horizontal,
                    buildDefaultDragHandles: false,
                    itemCount: _clips.length,
                    onReorder: _onReorder,
                    proxyDecorator: (child, index, animation) => Material(color: Colors.transparent, child: child),
                    itemBuilder: (context, index) {
                      return ReorderableDelayedDragStartListener(
                        key: ValueKey(_clips[index].id),
                        index: index,
                        child: _clipTile(index),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: _adding ? null : _addMedia,
                  child: Container(
                    width: 56,
                    height: 76,
                    decoration: BoxDecoration(
                      gradient: ReemColors.gradient,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: _adding
                        ? const Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                            ),
                          )
                        : const Icon(Icons.add_rounded, color: Colors.white, size: 30),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _clipTile(int index) {
    final clip = _clips[index];
    final selected = index == _sel;
    return GestureDetector(
      onTap: () => _selectClip(index),
      child: Container(
        width: 62,
        height: 80,
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          gradient: selected ? ReemColors.gradient : null,
          color: selected ? null : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (clip.thumb != null)
                Image.file(File(clip.thumb!), fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: ReemColors.surfaceHigh))
              else if (clip.isImage && clip.bytes != null)
                Image.memory(clip.bytes!, fit: BoxFit.cover, cacheWidth: 200, errorBuilder: (_, __, ___) => Container(color: ReemColors.surfaceHigh))
              else
                Container(
                  color: ReemColors.surfaceHigh,
                  child: const Icon(Icons.videocam_rounded, color: Colors.white38, size: 26),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                  color: Colors.black54,
                  child: Row(
                    children: [
                      Icon(clip.isImage ? Icons.image_rounded : Icons.videocam_rounded, color: Colors.white70, size: 10),
                      const SizedBox(width: 2),
                      Expanded(
                        child: Text(
                          _fmt(clip.lengthMs),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: GestureDetector(
                  onTap: () => _removeClip(index),
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                    child: const Icon(Icons.close_rounded, color: Colors.white, size: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomBar() {
    final user = _session.currentUser;
    final photo = absoluteMediaUrl(user?['profile_photo_path']?.toString());
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: _saving ? null : _postAsStory,
              child: Container(
                height: 54,
                decoration: BoxDecoration(
                  color: ReemColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: Colors.white24),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: const BoxDecoration(gradient: ReemColors.gradient, shape: BoxShape.circle),
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: ReemColors.surface,
                        backgroundImage: photo != null ? NetworkImage(photo) : null,
                        child: photo == null ? const Icon(Icons.person_rounded, color: Colors.white70, size: 16) : null,
                      ),
                    ),
                    const SizedBox(width: 9),
                    const Text('Ta story', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15.5)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              onTap: _saving ? null : _next,
              child: Container(
                height: 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: _saving ? null : ReemColors.gradient,
                  color: _saving ? ReemColors.surfaceHigh : null,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: _saving
                      ? null
                      : [BoxShadow(color: ReemColors.primary.withValues(alpha: 0.4), blurRadius: 16, offset: const Offset(0, 4))],
                ),
                child: _saving
                    ? const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                          ),
                          SizedBox(width: 10),
                          Text('Préparation…', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                        ],
                      )
                    : const Text('Suivant', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // FEUILLES D'OUTILS
  // ---------------------------------------------------------------------------

  Future<void> _showSheet({required String title, required Widget Function(StateSetter setSheet) builder}) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: Container(
            margin: const EdgeInsets.all(10),
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
            decoration: BoxDecoration(
              color: ReemColors.surface,
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: ReemColors.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.pop(sheetContext),
                      child: const Icon(Icons.check_circle_rounded, color: ReemColors.primary, size: 28),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                builder(setSheet),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showTrimSheet() {
    final clip = _clip;
    if (clip == null) return Future.value();

    return _showSheet(
      title: clip.isImage ? 'Durée de la photo' : 'Couper ce clip',
      builder: (setSheet) {
        void both(VoidCallback fn) {
          setState(fn);
          setSheet(() {});
        }

        if (clip.isImage) {
          return Column(
            children: [
              Text(_fmt(clip.endMs), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
              Slider(
                min: 1000,
                max: _photoMaxMs,
                divisions: 18,
                value: clip.endMs.clamp(1000, _photoMaxMs),
                activeColor: ReemColors.primary,
                onChanged: (v) => both(() => clip.endMs = v),
              ),
            ],
          );
        }

        return Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_fmt(clip.startMs), style: const TextStyle(color: Colors.white70)),
                Text('Durée : ${_fmt(clip.lengthMs)}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                Text(_fmt(clip.endMs), style: const TextStyle(color: Colors.white70)),
              ],
            ),
            RangeSlider(
              min: 0,
              max: clip.sourceMs,
              values: RangeValues(clip.startMs.clamp(0, clip.sourceMs), clip.endMs.clamp(0, clip.sourceMs)),
              activeColor: ReemColors.primary,
              onChanged: (values) {
                var start = values.start;
                var end = values.end;
                if (end - start < _minClipMs) {
                  if (start != clip.startMs) {
                    start = (end - _minClipMs).clamp(0, clip.sourceMs);
                  } else {
                    end = (start + _minClipMs).clamp(0, clip.sourceMs);
                  }
                }
                both(() {
                  clip.startMs = start;
                  clip.endMs = end;
                });
              },
              onChangeEnd: (values) => _player.seek(Duration(milliseconds: clip.startMs.round())),
            ),
            Text(
              'Durée d\'origine : ${_fmt(clip.sourceMs)}',
              style: const TextStyle(color: ReemColors.textMuted, fontSize: 12),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showCropSheet() {
    return _showSheet(
      title: 'Recadrer',
      builder: (setSheet) {
        void both(VoidCallback fn) {
          setState(fn);
          setSheet(() {});
        }

        Widget mode(String label, IconData icon, bool selected, VoidCallback onTap) {
          return Expanded(
            child: GestureDetector(
              onTap: onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: BoxDecoration(
                  gradient: selected ? ReemColors.gradient : null,
                  color: selected ? null : ReemColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, color: Colors.white, size: 19),
                    const SizedBox(width: 7),
                    Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                mode('Ajuster', Icons.fit_screen_rounded, !_cropFill, () => both(() => _cropFill = false)),
                const SizedBox(width: 10),
                mode('Remplir', Icons.crop_free_rounded, _cropFill, () => both(() => _cropFill = true)),
              ],
            ),
            if (_cropFill) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.zoom_in_rounded, color: Colors.white70),
                  Expanded(
                    child: Slider(
                      min: 1,
                      max: 4,
                      value: _zoom,
                      activeColor: ReemColors.primary,
                      onChanged: (v) => both(() => _zoom = v),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Recentrer',
                    icon: const Icon(Icons.restart_alt_rounded, color: Colors.white70),
                    onPressed: () => both(() {
                      _zoom = 1.0;
                      _panX = 0.0;
                      _panY = 0.0;
                    }),
                  ),
                ],
              ),
              const Text(
                'Glisse sur la vidéo pour la déplacer, pince pour zoomer. Le cadrage s\'applique à tous les clips.',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _showFiltersSheet() {
    final thumb = _clip?.thumb;
    final webSample = (_clip?.isImage ?? false) ? _clip?.bytes : null;
    final groups = ['Tous', ...ReemFilters.groups];

    return _showSheet(
      title: 'Filtres',
      builder: (setSheet) {
        final visible = _filterGroup == 'Tous'
            ? ReemFilters.all
            : ReemFilters.all.where((f) => f.group == _filterGroup).toList();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: groups.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final selected = groups[i] == _filterGroup;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _filterGroup = groups[i]);
                      setSheet(() {});
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        gradient: selected ? ReemColors.gradient : null,
                        color: selected ? null : ReemColors.surfaceHigh,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        groups[i],
                        style: TextStyle(color: Colors.white, fontWeight: selected ? FontWeight.w800 : FontWeight.w500, fontSize: 13),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 118,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: visible.length,
                itemBuilder: (context, i) {
                  final filter = visible[i];
                  final index = ReemFilters.all.indexOf(filter);
                  final selected = index == _filterIndex;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _filterIndex = index);
                      setSheet(() {});
                    },
                    child: Container(
                      width: 78,
                      margin: const EdgeInsets.only(right: 10),
                      child: Column(
                        children: [
                          Container(
                            width: 78,
                            height: 90,
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              gradient: selected ? ReemColors.gradient : null,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: ColorFiltered(
                                colorFilter: filter.colorFilter,
                                child: thumb != null
                                    ? Image.file(File(thumb), fit: BoxFit.cover, width: 74, height: 86,
                                        errorBuilder: (_, __, ___) => Container(color: ReemColors.surfaceHigh))
                                    : webSample != null
                                    ? Image.memory(webSample, fit: BoxFit.cover, width: 74, height: 86, cacheWidth: 150)
                                    : Container(
                                        decoration: const BoxDecoration(gradient: ReemColors.gradient),
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            filter.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: selected ? Colors.white : Colors.white70,
                              fontSize: 11.5,
                              fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Le filtre s\'applique à tous les clips.',
              style: TextStyle(color: ReemColors.textMuted, fontSize: 12),
            ),
          ],
        );
      },
    );
  }
}
