import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../services/direct_upload.dart';
import '../widgets/sticker_layer.dart';
import '../services/upload_tasks.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../services/blob_url_stub.dart' if (dart.library.js_interop) '../services/blob_url_web.dart';
import '../services/compose_client.dart';
import '../services/frame_strip_stub.dart' if (dart.library.js_interop) '../services/frame_strip_web.dart';
import '../services/web_video_look_stub.dart' if (dart.library.js_interop) '../services/web_video_look_web.dart';
import '../services/reem_filters.dart';
import '../camera/reem_look.dart';
import '../camera/look_sheet.dart';
import '../services/session_manager.dart';
import '../services/story_service.dart';
import '../services/video_edit_service.dart';
import '../services/web_media.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import '../widgets/clip_timeline.dart';
import '../widgets/trim_strip.dart';
import '../widgets/music_lane.dart';
import 'publish_details_screen.dart';
import '../services/pending_sound.dart';
import '../widgets/music_library_sheet.dart';
import '../widgets/filter_thumb.dart';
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
    this.speed = 1.0,
    List<ImageProvider>? frames,
  }) : frames = frames ?? const [];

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
  List<ImageProvider> frames; // images de la bande de la ligne de montage

  double speed; // 0,3 à 3 (vidéos seulement)

  double get lengthMs => endMs - startMs;

  /// Durée dans la vidéo montée (la vitesse change la durée)
  double get outMs => isImage ? lengthMs : lengthMs / speed;
}

class _ToolDef {
  const _ToolDef(this.icon, this.label, this.onTap, this.active);
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
}

/// Photo de l'état du montage, pour annuler / rétablir
class _ClipState {
  _ClipState(this.clip)
      : start = clip.startMs,
        end = clip.endMs,
        speed = clip.speed;
  final _Clip clip;
  final double start;
  final double end;
  final double speed;
}

class _Snap {
  _Snap({
    required this.clips,
    required this.sel,
    required this.look,
    required this.cropFill,
    required this.zoom,
    required this.panX,
    required this.panY,
    required this.origVol,
    required this.musicVol,
  });
  final List<_ClipState> clips;
  final int sel;
  final ReemLook look;
  final bool cropFill;
  final double zoom;
  final double panX;
  final double panY;
  final double origVol;
  final double musicVol;

  String get signature =>
      '${clips.map((c) => '${c.clip.id}:${c.start.round()}:${c.end.round()}:${c.speed}').join('|')}'
      '#${jsonEncode(look.toJson())}#$cropFill:$zoom:$panX:$panY#$origVol:$musicVol';
}

/// Éditeur façon TikTok / CapCut : aperçu, ligne de clips (couper, déplacer, supprimer, ajouter),
/// filtres, recadrage, musique. « Suivant » mène au formulaire de publication.
class MediaEditorScreen extends StatefulWidget {
  const MediaEditorScreen({super.key, this.mediaPaths = const [], this.webMedia = const [], this.replaceDraftId});

  final int? replaceDraftId; // brouillon rouvert : remplacé à l'enregistrement

  final List<String> mediaPaths; // application : chemins de fichiers
  final List<WebMedia> webMedia; // navigateur : fichiers en mémoire

  @override
  State<MediaEditorScreen> createState() => _MediaEditorScreenState();
}

class _MediaEditorScreenState extends State<MediaEditorScreen> with WidgetsBindingObserver {
  static const double _photoDefaultMs = 3000;
  static const double _photoMaxMs = 60000;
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
  bool _editClips = false; // téléphone : panneau de montage (timeline) ouvert
  bool _playing = false;
  bool _restartingLoop = false;
  int _lastTrimSeekUs = 0;
  Timer? _imageTimer;
  String _voice = ''; // effet de voix
  final List<Sticker> _stickers = [];
  bool _imagePlaying = false; // lecture d'une photo (elle n'a pas de lecteur vidéo)
  bool get _isPlaying => _clip?.isImage == true ? _imagePlaying : _playing;

  ReemLook _look = ReemLook.none; // filtre + intensité + effets + ajustements
  final ValueNotifier<ReemLook> _lookN = ValueNotifier<ReemLook>(ReemLook.none);
  int get _filterIndex => _look.filterIndex;
  String _filterGroup = 'Tous';
  bool _cropFill = false;
  double _zoom = 1.0;
  double _panX = 0.0;
  double _panY = 0.0;
  double _gestureZoom = 1.0;
  double _origVol = 1.0; // volume du son d'origine (0 = coupé)
  double _musicVol = 1.0;
  String? _musicPath; // application : fichier audio · navigateur : nom du fichier
  WebMedia? _musicWeb; // navigateur : fichier audio en mémoire
  String _musicTitle = '';
  int? _musicTrackId; // morceau REEM MUSIC (null = fichier importé)
  int _musicStartMs = 0;
  int _musicEndMs = 0;
  StreamSubscription<Duration>? _musicPosSub;
  StreamSubscription<Duration>? _musicDurSub;
  double _musicSongMs = 0; // durée de toute la chanson
  List<double> _musicWave = const []; // forme d'onde de la chanson (peut être vide)
  Player? _musicPlayer; // écoute de la musique choisie pendant l'aperçu
  String? _appliedLookKey;
  final ValueNotifier<double> _playhead = ValueNotifier<double>(0);

  bool get _muted => _origVol <= 0;

  void _applyMute() => DirectUpload.muteVideos([for (final c in _clips) if (c.url != null) c.url!], _muted);
  bool get _hasMusic => _musicPath != null;
  final List<String> _blobUrls = [];

  // Les services de montage lisent ce filtre : il porte tout le look (intensité, effets, ajustements)
  ReemFilter get _filter => _look.asFilter;
  _Clip? get _clip => _clips.isEmpty ? null : _clips[_sel.clamp(0, _clips.length - 1)];
  double get _totalMs => _clips.fold(0.0, (sum, c) => sum + c.outMs);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player = Player();
    _controller = VideoController(_player);
    _subs.add(_player.stream.playing.listen((v) {
      if (mounted) setState(() => _playing = v);
      _syncMusic(v);
    }));
    _subs.add(_player.stream.position.listen(_onPosition));
    _subs.add(_player.stream.width.listen((_) => _syncAspectFromPlayer()));
    _subs.add(_player.stream.height.listen((_) => _syncAspectFromPlayer()));
    if (kIsWeb) _subs.add(_player.stream.duration.listen(_onDuration));
    _lookN.addListener(_onLookChanged);
    _loadInitial();
  }

  void _onLookChanged() {
    if (mounted) setState(() => _look = _lookN.value);
  }

  @override
  void dispose() {
    _lookN.removeListener(_onLookChanged);
    _lookN.dispose();
    WidgetsBinding.instance.removeObserver(this);
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    _musicPosSub?.cancel();
    _musicDurSub?.cancel();
    _musicPlayer?.dispose();
    _imageTimer?.cancel();
    _playhead.dispose();
    if (kIsWeb) applyVideoLook(null); // retire le filtre des autres vidéos de la page
    for (final url in _blobUrls) {
      revokeBlobUrl(url);
    }
    super.dispose();
  }

  // Dès que cet écran est recouvert par un autre (publication…), plus aucun son ne doit sortir
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.of(context)) {
      _player.pause();
      _musicPlayer?.pause();
    }
  }

  /// La musique démarre dans le geste du doigt : iPhone refuse de la lancer autrement.
  void _togglePlayback() {
    final clip = _clip;
    if (clip != null && clip.isImage) {
      if (_imagePlaying) {
        _imageTimer?.cancel();
        _musicPlayer?.pause();
        setState(() => _imagePlaying = false);
      } else {
        // Reprend où on s'était arrêté, ou au début si la photo est finie
        final done = _playhead.value - clip.startMs;
        final from = done >= clip.lengthMs - 80 ? 0.0 : done.clamp(0.0, clip.lengthMs).toDouble();
        _seekMusicTo(_offsetMs(_sel) + from);
        if (_musicVol > 0) _musicPlayer?.play();
        _startImagePlayback(_sel, clip, from: from);
      }
      return;
    }
    if (_playing) {
      _player.pause();
      _musicPlayer?.pause();
    } else {
      if (_musicVol > 0) _musicPlayer?.play();
      _player.play();
      _applyMute();
    }
  }

  void _syncMusic(bool videoPlaying) {
    final music = _musicPlayer;
    if (music == null || _clip?.isImage == true) return; // une photo pilote elle-même sa musique
    if (videoPlaying && _musicVol > 0) {
      music.play();
    } else {
      music.pause();
    }
  }

  // ----- Musique continue sur toute la vidéo montée (elle ne repart pas à chaque morceau) -----

  // Durée des clips placés avant celui-ci = où il commence sur la ligne de montage
  double _offsetMs(int index) {
    var total = 0.0;
    for (var i = 0; i < index && i < _clips.length; i++) {
      total += _clips[i].outMs;
    }
    return total;
  }

  // Place la musique là où elle doit être pour cet instant de la vidéo montée
  void _seekMusicTo(double timelineMs) {
    final m = _musicPlayer;
    if (m == null) return;
    final from = _musicStartMs.toDouble();
    final end = (_musicEndMs > _musicStartMs ? _musicEndMs : _musicSongMs.round()).toDouble();
    var t = from + math.max(0.0, timelineMs);
    if (end > from && t >= end) t = from + ((t - from) % (end - from));
    m.seek(Duration(milliseconds: t.round()));
  }

  // Instant actuel sur la ligne de montage
  double _timelineNowMs() {
    final clip = _clip;
    if (clip == null) return 0;
    final inClip = (_playhead.value - clip.startMs).clamp(0.0, clip.lengthMs).toDouble() / (clip.isImage ? 1.0 : clip.speed);
    return _offsetMs(_sel) + inClip;
  }

  // Fin d'un clip : on enchaîne avec le suivant (la musique continue) ; après le dernier, tout recommence
  Future<void> _advance() async {
    if (_restartingLoop || _clips.isEmpty) return;
    _restartingLoop = true;
    try {
      final next = _sel + 1 < _clips.length ? _sel + 1 : 0;
      if (next == 0) _seekMusicTo(0);
      if (_clips.length > 1) {
        await _selectClip(next, auto: true);
      } else {
        final clip = _clips[0];
        if (!clip.isImage) await _player.seek(Duration(milliseconds: clip.startMs.round()));
      }
    } finally {
      _restartingLoop = false;
    }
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
    // Carte texte : la durée choisie à l'écriture
    final textMs = PendingSound.takeImageMs();
    if (textMs != null) {
      for (final c in made) {
        if (c.isImage) c.endMs = textMs.clamp(_minClipMs, c.sourceMs).toDouble();
      }
    }
    if (made.isEmpty) {
      _toast('Impossible de lire ce média.');
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _clips.addAll(made);
      _loading = false;
    });
    _generateAllFrames();
    await _selectClip(0);
    // Son venant d'une vidéo du fil (« utiliser ce son »)
    // Caméra d'ordinateur : même cadrage que l'aperçu (remplir le cadre 9:16 ou image entière)
    final cameraCrop = PendingSound.takeCropFill();
    if (cameraCrop != null && mounted) setState(() => _cropFill = cameraCrop);
    // Zoom numérique fait dans la caméra : même cadrage que l'aperçu
    final cameraZoom = PendingSound.takeZoom();
    if (cameraZoom != null && mounted) {
      setState(() {
        _cropFill = true;
        _zoom = cameraZoom.clamp(1.0, 4.0).toDouble();
      });
    }
    final cameraFilter = PendingSound.takeFilter();
    final cameraLook = PendingSound.takeLook();
    if (cameraLook != null && mounted) {
      // look complet choisi dans la caméra (filtre, intensité, effets, ajustements)
      final l = ReemLook.fromJson(cameraLook);
      _lookN.value = l;
      setState(() => _look = l);
    } else if (cameraFilter != null && cameraFilter > 0 && cameraFilter < ReemFilters.all.length && mounted) {
      final l = ReemLook(filterIndex: cameraFilter);
      _lookN.value = l;
      setState(() => _look = l);
    }
    final pending = PendingSound.take();
    if (pending != null && mounted) await _setMusic(pending);
  }

  // Images de la bande « large » : prises en arrière-plan, la ligne de montage est utilisable tout de suite
  bool _framesRunning = false;
  Future<void> _generateAllFrames() async {
    if (_framesRunning) return;
    _framesRunning = true;
    try {
      for (final clip in List<_Clip>.of(_clips)) {
        if (!mounted) return;
        await _generateFrames(clip);
      }
    } finally {
      _framesRunning = false;
    }
  }

  Future<void> _generateFrames(_Clip clip) async {
    if (clip.frames.isNotEmpty) return;
    var frames = <ImageProvider>[];
    try {
      if (clip.isImage) {
        final count = (clip.sourceMs / 1000).round().clamp(2, 12).toInt();
        final ImageProvider image = clip.bytes != null
            ? MemoryImage(clip.bytes!)
            : ResizeImage(FileImage(File(clip.path)), width: 200);
        frames = List<ImageProvider>.filled(count, image);
      } else {
        final count = (clip.sourceMs / 1000 * 1.3).ceil().clamp(4, 22).toInt();
        if (kIsWeb) {
          if (clip.url == null) return;
          final shots = await captureVideoFrames(clip.url!, count, clip.sourceMs);
          frames = [for (final b in shots) MemoryImage(b)];
        } else {
          final files = await _service.filmstrip(clip.path, clip.sourceMs, count);
          frames = [for (final f in files) FileImage(File(f))];
        }
      }
    } catch (_) {
      return;
    }
    if (!mounted || frames.isEmpty) return;
    // Le clip a pu être supprimé entre-temps : on met à jour tous les morceaux de ce même fichier
    setState(() {
      for (final c in _clips) {
        if (c.path == clip.path && c.url == clip.url && c.frames.isEmpty) c.frames = frames;
      }
      clip.frames = frames;
    });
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
    _generateAllFrames();
    if (added == 0) {
      _toast('Format non pris en charge.');
    } else {
      await _selectClip(firstNew);
    }
  }

  void _startImagePlayback(int index, _Clip clip, {double from = 0}) {
    _imageTimer?.cancel();
    final started = DateTime.now().subtract(Duration(milliseconds: from.round()));
    _playhead.value = clip.startMs + from;
    setState(() => _imagePlaying = true);
    _imageTimer = Timer.periodic(const Duration(milliseconds: 60), (t) {
      if (!mounted || _sel != index || _clips.indexOf(clip) != index) {
        t.cancel();
        return;
      }
      final elapsed = DateTime.now().difference(started).inMilliseconds.toDouble();
      if (elapsed >= clip.lengthMs) {
        t.cancel();
        _playhead.value = clip.endMs;
        if (_clips.length > 1) {
          _advance();
        } else {
          _musicPlayer?.pause();
          setState(() => _imagePlaying = false);
        }
        return;
      }
      _playhead.value = clip.startMs + elapsed;
    });
  }

  Future<void> _selectClip(int index, {bool auto = false}) async {
    if (index < 0 || index >= _clips.length) return;
    _imageTimer?.cancel();
    setState(() => _sel = index);
    final clip = _clips[index];
    // Choix à la main : la musique se place à l'endroit correspondant de la vidéo montée
    if (!auto) _seekMusicTo(_offsetMs(index));
    if (clip.isImage) {
      await _player.pause();
      if (_musicVol > 0) _musicPlayer?.play();
      // Lecture enchaînée : la photo reste affichée sa durée (le curseur avance), puis on passe au clip suivant
      _startImagePlayback(index, clip);
      return;
    }
    final source = (kIsWeb && clip.url != null) ? clip.url! : Uri.file(clip.path).toString();
    await _player.open(Media(source), play: false);
    await _player.setPlaylistMode(PlaylistMode.single);
    await _player.setVolume(_origVol * 100);
    await _player.setRate(clip.speed);
    await _player.seek(Duration(milliseconds: clip.startMs.round()));
    await _player.play();
    _applyMute();
  }

  Future<void> _removeClip(int index) async {
    if (_clips.length <= 1) {
      _toast('Il faut garder au moins un clip.');
      return;
    }
    _pushHistory();
    final selectedId = _clip?.id;
    setState(() => _clips.removeAt(index));
    final newIndex = _clips.indexWhere((c) => c.id == selectedId);
    await _selectClip(newIndex >= 0 ? newIndex : (index - 1).clamp(0, _clips.length - 1));
  }

  // Déplace le clip sélectionné vers la gauche (-1) ou la droite (+1)
  void _moveSelected(int direction) {
    final target = _sel + direction;
    if (target < 0 || target >= _clips.length) return;
    _pushHistory();
    setState(() {
      final moved = _clips.removeAt(_sel);
      _clips.insert(target, moved);
      _sel = target;
    });
  }

  // Coupe le clip sélectionné en deux, à l'endroit de la tête de lecture
  void _splitAtPlayhead() {
    final clip = _clip;
    if (clip == null) return;
    final position = clip.isImage
        ? clip.startMs + clip.lengthMs / 2
        : _player.state.position.inMilliseconds.toDouble();
    if (position - clip.startMs < _minClipMs || clip.endMs - position < _minClipMs) {
      _toast('Touche la bande pour placer la tête de lecture à l\'intérieur du clip, puis réessaie.');
      return;
    }
    final second = _Clip(
      id: _nextId++,
      path: clip.path,
      isImage: clip.isImage,
      sourceMs: clip.sourceMs,
      startMs: position,
      endMs: clip.endMs,
      thumb: clip.thumb,
      aspect: clip.aspect,
      bytes: clip.bytes,
      url: clip.url,
      speed: clip.speed,
      frames: clip.frames,
    );
    _pushHistory();
    setState(() {
      clip.endMs = position;
      _clips.insert(_sel + 1, second);
    });
    _toast('Clip coupé en deux. Sélectionne une partie pour la supprimer ou la déplacer.');
  }

  void _duplicateSelected() {
    final clip = _clip;
    if (clip == null) return;
    final copy = _Clip(
      id: _nextId++,
      path: clip.path,
      isImage: clip.isImage,
      sourceMs: clip.sourceMs,
      startMs: clip.startMs,
      endMs: clip.endMs,
      thumb: clip.thumb,
      aspect: clip.aspect,
      bytes: clip.bytes,
      url: clip.url,
      speed: clip.speed,
      frames: clip.frames,
    );
    _pushHistory();
    setState(() => _clips.insert(_sel + 1, copy));
  }

  // Poignées de la ligne de montage : on ignore le début ou la fin du clip
  void _onTrimDrag(int index, double start, double end) {
    if (index < 0 || index >= _clips.length) return;
    final clip = _clips[index];
    final startChanged = (start - clip.startMs).abs() > 0.5;
    setState(() {
      clip.startMs = start;
      clip.endMs = end;
    });
    if (!clip.isImage && index == _sel) {
      if (_player.state.playing) _player.pause();
      _musicPlayer?.pause();
      final double shown = startChanged ? start : (end - 150).clamp(start, end).toDouble();
      _playhead.value = shown;
      // Un déplacement de l'image toutes les 100 ms au plus : la poignée suit le doigt sans saccade
      final now = DateTime.now().microsecondsSinceEpoch;
      if (now - _lastTrimSeekUs >= 100000) {
        _lastTrimSeekUs = now;
        _player.seek(Duration(milliseconds: shown.round()));
      }
    }
  }

  void _onTrimEnd(int index) {
    if (index != _sel || index >= _clips.length) return;
    final clip = _clips[index];
    if (clip.isImage) return;
    _seekMusicTo(_offsetMs(index));
    _player.seek(Duration(milliseconds: clip.startMs.round()));
    _player.play();
  }

  void _seekTo(double ms) {
    final clip = _clip;
    if (clip == null || clip.isImage) return;
    _playhead.value = ms;
    _player.seek(Duration(milliseconds: ms.round()));
    _seekMusicTo(_offsetMs(_sel) + (ms - clip.startMs) / clip.speed);
  }

  void _onPosition(Duration position) {
    final clip = _clip;
    if (!mounted || clip == null || clip.isImage || _restartingLoop) return;
    _playhead.value = position.inMilliseconds.toDouble();
    if (_player.state.playing && position.inMilliseconds >= clip.endMs) {
      _advance();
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

  // Bibliothèque de sons REEM (populaires + recherche) ou fichier de l'appareil
  Future<void> _openMusicLibrary() async {
    await _player.pause();
    await _musicPlayer?.pause();
    if (!mounted) return;
    final sound = await showMusicLibrary(context);
    if (sound == null || !mounted) return;
    await _setMusic(sound);
  }

  Future<void> _setMusic(PickedSound sound) async {
    String source;
    if (kIsWeb) {
      final url = createBlobUrl(sound.bytes, sound.fileName.toLowerCase().endsWith('.mp4') ? 'video/mp4' : 'audio/mpeg');
      if (url.isEmpty) {
        _toast('Impossible de lire ce son.');
        return;
      }
      _blobUrls.add(url);
      _musicWeb = WebMedia(sound.bytes, sound.fileName);
      _musicPath = sound.fileName;
      source = url;
    } else {
      final dir = await getTemporaryDirectory();
      final dot = sound.fileName.lastIndexOf('.');
      final ext = dot < 0 ? 'mp3' : sound.fileName.substring(dot + 1);
      final path = '${dir.path}${Platform.pathSeparator}reem_music_${DateTime.now().microsecondsSinceEpoch}.$ext';
      await File(path).writeAsBytes(sound.bytes, flush: true);
      _musicPath = path;
      source = Uri.file(path).toString();
    }
    _musicTitle = sound.title;
    _musicTrackId = sound.trackId;
    _musicStartMs = sound.startMs;
    _musicEndMs = sound.endMs;
    _musicSongMs = sound.durationMs.toDouble();
    _musicWave = sound.waveform ?? const [];

    final music = _musicPlayer ??= Player();
    try {
      await music.open(Media(source), play: false);
      await music.setPlaylistMode(PlaylistMode.loop);
      await music.setVolume(_musicVol * 100);
      // REEM MUSIC : la musique commence au passage choisi et reboucle sur ce passage
      if (_musicStartMs > 0) await music.seek(Duration(milliseconds: _musicStartMs));
      // Durée réelle de la chanson (fichier importé : le passage par défaut suit la durée de la vidéo)
      await _musicDurSub?.cancel();
      _musicDurSub = music.stream.duration.listen((d) {
        if (!mounted || d <= Duration.zero) return;
        setState(() {
          _musicSongMs = d.inMilliseconds.toDouble();
          if (_musicEndMs <= 0 || _musicEndMs > _musicSongMs) {
            _musicEndMs = math.min(_musicSongMs, _musicStartMs + math.max(_totalMs, 1000.0)).round();
          }
        });
      });
      await _musicPosSub?.cancel();
      _musicPosSub = music.stream.position.listen((pos) {
        if (_musicEndMs > 0 && pos.inMilliseconds >= _musicEndMs) {
          music.seek(Duration(milliseconds: _musicStartMs));
        }
      });
    } catch (_) {
      _toast('Impossible de lire ce son.');
    }

    if (sound.trackId != null) {
      // Volumes choisis dans l'écran de découpage de REEM MUSIC
      _musicVol = sound.musicVolume;
      setState(() => _origVol = sound.originalVolume);
      await _player.setVolume(_origVol * 100);
      await music.setVolume(_musicVol * 100);
      _toast('Son ajouté. Règle les volumes avec « Volume ».');
    } else {
      // Les deux sons jouent : on coupe ou on baisse l'un ou l'autre avec « Volume »
      setState(() => _origVol = 1.0);
      await _player.setVolume(100);
      _toast('Son ajouté. Règle les deux volumes avec « Volume ».');
    }
    await _selectClip(_sel);
  }

  void _clearMusic() {
    _musicPosSub?.cancel();
    _musicPosSub = null;
    _musicDurSub?.cancel();
    _musicDurSub = null;
    _musicSongMs = 0;
    _musicWave = const [];
    _musicTrackId = null;
    _musicStartMs = 0;
    _musicEndMs = 0;
    _musicPlayer?.pause();
    _musicPlayer?.dispose();
    _musicPlayer = null;
    setState(() {
      _musicPath = null;
      _musicWeb = null;
      _musicTitle = '';
      if (_origVol <= 0) _origVol = 1.0;
    });
    _player.setVolume(_origVol * 100);
  }

  // Piste musicale : on choisit quel passage de la chanson accompagne la vidéo
  void _onMusicRange(double startMs, double endMs) {
    setState(() {
      _musicStartMs = startMs.round();
      _musicEndMs = endMs.round();
    });
  }

  void _onMusicRangeEnd() {
    _seekMusicTo(_timelineNowMs());
    if (_player.state.playing) _musicPlayer?.play();
  }

  void _toggleOriginal() {
    setState(() => _origVol = _origVol <= 0 ? 1.0 : 0.0);
    _player.setVolume(_origVol * 100);
    _applyMute();
  }

  String _baseName(String path) => path.split('\\').last.split('/').last;

  // ---------------------------------------------------------------------------
  // RENDU
  // ---------------------------------------------------------------------------

  Future<String?> _render() async {
    setState(() => _saving = true);
    try {
      await _player.pause();
      await _musicPlayer?.pause();
      return await _service.renderTimeline(
        clips: [
          for (final c in _clips)
            ClipSpec(path: c.path, isImage: c.isImage, startMs: c.startMs, endMs: c.endMs, speed: c.speed),
        ],
        muteOriginal: _muted,
        filter: _filter,
        musicPath: _musicPath,
        musicStartMs: _musicStartMs.toDouble(),
        cropFill: _cropFill,
        zoom: _zoom,
        panX: _panX,
        panY: _panY,
        originalVolume: _origVol,
        musicVolume: _musicVol,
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
      await _musicPlayer?.pause();
      return await ComposeClient().compose(
        clips: [
          for (final c in _clips)
            ComposeClip(media: WebMedia(c.bytes!, c.path), startMs: c.startMs, endMs: c.endMs, speed: c.speed),
        ],
        mute: _muted,
        filter: _filter,
        cropFill: _cropFill,
        zoom: _zoom,
        panX: _panX,
        panY: _panY,
        music: _musicWeb,
        originalVolume: _origVol,
        musicVolume: _musicVol,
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

    // On copie tout ce qu'il faut maintenant : le montage se fera plus tard, en arrière-plan
    final muted = _muted;
    final filter = _filter;
    final musicPath = _musicPath;
    final cropFill = _cropFill;
    final zoom = _zoom;
    final panX = _panX;
    final panY = _panY;
    final origVol = _origVol;
    final musicVol = _musicVol;
    final trackId = _musicTrackId;
    final musicStartMs = _musicStartMs;
    final musicEndMs = _musicEndMs;
    final musicTitleCopy = _musicTitle;
    final service = _service;
    final stamp = DateTime.now().millisecondsSinceEpoch;

    await _player.pause();
    await _musicPlayer?.pause();

    Future<PreparedMedia?> Function() prepare;
    // Vidéo seule et non modifiée : on l'envoie telle quelle, sans montage sur le serveur
    // (c'est ce montage qui est très long, voire échoue, depuis un navigateur).
    final only = _clips.length == 1 ? _clips.first : null;
    final untouched = kIsWeb &&
        only != null &&
        !only.isImage &&
        only.bytes != null &&
        only.startMs <= 0 &&
        only.endMs >= only.sourceMs - 100 &&
        only.speed == 1.0 &&
        _stickers.isEmpty &&
        _voice.isEmpty &&
        _look == ReemLook.none &&
        !muted &&
        origVol == 1.0 &&
        trackId == null &&
        _musicWeb == null &&
        !cropFill &&
        zoom == 1.0 &&
        panX == 0 &&
        panY == 0;
    if (untouched) {
      final bytes = only.bytes!;
      final name = _baseName(only.path);
      prepare = () async => PreparedMedia(bytes: bytes, fileName: name);
    } else if (kIsWeb) {
      final clips = [
        for (final c in _clips) ComposeClip(media: WebMedia(c.bytes!, c.path), startMs: c.startMs, endMs: c.endMs, speed: c.speed),
      ];
      final music = _musicWeb;
      final voice = _voice;
      final stickers = List<Sticker>.of(_stickers);
      prepare = () async {
        final bytes = await ComposeClient().compose(
          voice: voice,
          overlay: stickers.isEmpty ? null : await renderStickers(stickers),
          clips: clips,
          mute: muted,
          filter: filter,
          cropFill: cropFill,
          zoom: zoom,
          panX: panX,
          panY: panY,
          music: music, // le serveur a besoin du fichier, même pour un son Reem
          musicTrackId: trackId,
          musicStartMs: musicStartMs.toDouble(),
          originalVolume: origVol,
          musicVolume: musicVol,
        );
        return PreparedMedia(bytes: bytes, fileName: 'reem_$stamp.mp4');
      };
    } else {
      final specs = [
        for (final c in _clips) ClipSpec(path: c.path, isImage: c.isImage, startMs: c.startMs, endMs: c.endMs, speed: c.speed),
      ];
      final stickers = List<Sticker>.of(_stickers);
      final voice = _voice;
      prepare = () async {
        var out = await service.renderTimeline(
          voice: voice,
          clips: specs,
          muteOriginal: muted,
          filter: filter,
          musicPath: musicPath,
          musicStartMs: musicStartMs.toDouble(),
          cropFill: cropFill,
          zoom: zoom,
          panX: panX,
          panY: panY,
          originalVolume: origVol,
          musicVolume: musicVol,
        );
        if (out != null && stickers.isNotEmpty) out = await service.burnOverlay(out, await renderStickers(stickers));
        return out == null ? null : PreparedMedia(path: out);
      };
    }

    if (!mounted) return;
    // Fenêtre « Suivant » immédiate : description et visibilité, puis « Publier » lance le montage + l'envoi
    final posted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PublishDetailsScreen(
          prepare: prepare,
          summary: '${_clips.length} clip${_clips.length > 1 ? 's' : ''} · ${_fmt(_totalMs)}',
          musicLabel: musicTitleCopy,
          // REEM MUSIC : le morceau, le passage et les volumes sont enregistrés avec la vidéo
          extraFields: {
                  if (widget.replaceDraftId != null) 'replace_draft_id': '${widget.replaceDraftId}',
                  if (trackId != null) ...{
                  'music_track_id': '$trackId',
                  'music_start_ms': '$musicStartMs',
                  'music_end_ms': '$musicEndMs',
                  'music_volume': musicVol.toStringAsFixed(2),
                  'original_volume': origVol.toStringAsFixed(2),
                  },
          },
        ),
      ),
    );
    if (!mounted) return;
    if (posted == true) {
      Navigator.of(context).pop(true);
    } else {
      _selectClip(_sel);
    }
  }

  /// Story : on part tout de suite à l'accueil, le montage et l'envoi se font en arrière-plan.
  Future<void> _postAsStory() async {
    if (_saving || _loading) return;
    if (_totalMs > 30000) {
      _toast('Une story dure 30 s maximum : raccourcis tes clips (durée actuelle ${_fmt(_totalMs)}).');
      return;
    }

    // On copie tout ce qu'il faut maintenant : l'écran sera fermé pendant le montage
    final muted = _muted;
    final filter = _filter;
    final musicPath = _musicPath;
    final cropFill = _cropFill;
    final zoom = _zoom;
    final panX = _panX;
    final panY = _panY;
    final origVol = _origVol;
    final musicVol = _musicVol;
    final trackId = _musicTrackId;
    final musicStartMs = _musicStartMs;
    final musicEndMs = _musicEndMs;
    final musicTitleCopy = _musicTitle;
    final service = _service;
    final stamp = DateTime.now().millisecondsSinceEpoch;

    await _player.pause();
    await _musicPlayer?.pause();

    if (kIsWeb) {
      final clips = [
        for (final c in _clips) ComposeClip(media: WebMedia(c.bytes!, c.path), startMs: c.startMs, endMs: c.endMs, speed: c.speed),
      ];
      final music = _musicWeb;
      UploadTasks.publishStory(
        prepare: () async {
          final bytes = await ComposeClient().compose(
            clips: clips,
            mute: muted,
            filter: filter,
            cropFill: cropFill,
            zoom: zoom,
            panX: panX,
            panY: panY,
            music: music, // le serveur a besoin du fichier, même pour un son Reem
            musicTrackId: trackId,
            musicStartMs: musicStartMs.toDouble(),
            originalVolume: origVol,
            musicVolume: musicVol,
          );
          return PreparedMedia(bytes: bytes, fileName: 'story_$stamp.mp4');
        },
      );
    } else {
      final specs = [
        for (final c in _clips) ClipSpec(path: c.path, isImage: c.isImage, startMs: c.startMs, endMs: c.endMs, speed: c.speed),
      ];
      UploadTasks.publishStory(
        prepare: () async {
          final out = await service.renderTimeline(
            clips: specs,
            muteOriginal: muted,
            filter: filter,
            musicPath: musicPath,
            musicStartMs: musicStartMs.toDouble(),
            cropFill: cropFill,
            zoom: zoom,
            panX: panX,
            panY: panY,
            originalVolume: origVol,
            musicVolume: musicVol,
          );
          return out == null ? null : PreparedMedia(path: out);
        },
      );
    }

    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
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
        body: _loading
            ? const SafeArea(child: Center(child: CircularProgressIndicator(color: ReemColors.primary)))
            : LayoutBuilder(
                builder: (context, box) {
                  // Ordinateur : comme TikTok Studio, l'écran entier est utilisé (aperçu + outils + timeline large)
                  final desktop = box.maxWidth >= 900 && box.maxWidth / box.maxHeight > 1.1;
                  return desktop ? _desktopLayout() : _mobileLayout();
                },
              ),
      ),
    );
  }

  // ---- Téléphone : vidéo plein écran, outils à droite, timeline seulement en mode « Modifier » ----
  Widget _mobileLayout() {
    return Stack(
      children: [
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, box) => Container(color: Colors.black, child: _frameContent(box.maxWidth, box.maxHeight)),
          ),
        ),
        const Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 150,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xAA000000), Color(0x00000000)],
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          child: Column(
            children: [
              _topBar(),
              Expanded(child: _previewArea()),
              DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0xCC06030F), Color(0xEE06030F)],
                    stops: [0, 0.22, 1],
                  ),
                ),
                child: _editClips
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _timeline(),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                            child: GestureDetector(
                              onTap: () {
                                setState(() => _editClips = false);
                              },
                              child: Container(
                                height: 48,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(26)),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.check_rounded, color: Colors.white),
                                    SizedBox(width: 8),
                                    Text('Terminé', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15.5)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : _bottomBar(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---- Ordinateur : grand aperçu à gauche, panneau d'outils à droite, timeline compacte en bas ----
  Widget _desktopLayout() {
    // (titre de section, libellés, colonnes)
    const groups = <(String, List<String>, int)>[
      ('Image', ['Recadrer', 'Filtres', 'Effets', 'Réglages'], 2),
      ('Son', ['Sons', 'Volume', 'Voix'], 2),
      ('Clip sélectionné', ['Scinder', 'Durée', 'Vitesse', 'Dupliquer', 'Supprimer', 'Avant', 'Après'], 3),
    ];
    final tools = [..._toolDefs(desktop: true), ..._clipToolDefs()];

    Widget tile(_ToolDef t, double width, bool compact) {
      final enabled = t.onTap != null;
      return SizedBox(
        width: width,
        child: Opacity(
          opacity: enabled ? 1 : 0.35,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: t.onTap,
              child: Container(
                padding: EdgeInsets.symmetric(vertical: compact ? 10 : 14),
                decoration: BoxDecoration(
                  gradient: t.active
                      ? LinearGradient(colors: [
                          ReemColors.primary.withValues(alpha: 0.35),
                          ReemColors.accent.withValues(alpha: 0.25),
                        ])
                      : null,
                  color: t.active ? null : Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: t.active ? ReemColors.primary : Colors.white10),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(t.icon, color: t.active ? ReemColors.accent : Colors.white, size: compact ? 20 : 24),
                    SizedBox(height: compact ? 4 : 6),
                    Text(
                      t.label,
                      maxLines: 1,
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: compact ? 11.5 : 12.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SafeArea(
      child: Container(
        color: const Color(0xFF0B0714),
        child: Column(
          children: [
            _topBar(),
            Expanded(
              child: Row(
                children: [
                  // Aperçu : toute la hauteur disponible
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final h = box.maxHeight - 6;
                        final w = math.min(box.maxWidth - 16, h * 9 / 16);
                        return Center(
                          child: SizedBox(
                            width: w,
                            height: h,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: ColoredBox(color: Colors.black, child: _frameContent(w, h)),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  // Panneau de droite : outils, puis boutons Story / Suivant toujours visibles
                  Container(
                    width: 380,
                    margin: const EdgeInsets.fromLTRB(0, 2, 16, 8),
                    decoration: BoxDecoration(
                      color: ReemColors.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white10),
                    ),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
                          child: Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'Modifier la vidéo',
                                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(12)),
                                child: Text(
                                  _fmt(_totalMs),
                                  style: TextStyle(
                                    color: _totalMs > 60000 ? ReemColors.accent : Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                            children: [
                              for (final g in groups) ...[
                                Padding(
                                  padding: const EdgeInsets.only(top: 12, bottom: 8),
                                  child: Text(
                                    g.$1.toUpperCase(),
                                    style: const TextStyle(
                                      color: ReemColors.textMuted,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                ),
                                LayoutBuilder(
                                  builder: (context, box) {
                                    final cols = g.$3;
                                    final w = (box.maxWidth - 8.0 * (cols - 1)) / cols;
                                    return Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final t in tools)
                                          if (g.$2.contains(t.label)) tile(t, w, cols == 3),
                                      ],
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                        const Divider(height: 1, color: Colors.white10),
                        _bottomBar(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Timeline : bandeau compact sur toute la largeur (les outils du clip sont dans le panneau)
            Container(
              decoration: const BoxDecoration(
                color: Color(0xFF100A1F),
                border: Border(top: BorderSide(color: Colors.white10)),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1300),
                  child: _timeline(showClipTools: false),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Application en arrière-plan : on coupe tout son (vidéo et musique)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _player.pause();
      _musicPlayer?.pause();
    }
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
    final musicLabel = !_hasMusic ? 'Ajouter un son' : (_musicTitle.isEmpty ? _baseName(_musicPath!) : _musicTitle);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Row(
        children: [
          _roundButton(Icons.arrow_back_ios_new_rounded, () => Navigator.of(context).pop()),
          Expanded(
            child: Center(
              child: GestureDetector(
                onTap: _openMusicLibrary,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 240),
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
                      if (_hasMusic) ...[
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: _clearMusic,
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
            _toggleOriginal,
            active: _muted,
          ),
        ],
      ),
    );
  }

  // Liste des outils (téléphone : colonne d'icônes à droite ; ordinateur : panneau à droite)
  List<_ToolDef> _toolDefs({required bool desktop}) => [
        if (!desktop) _ToolDef(Icons.content_cut_rounded, 'Modifier', () => setState(() => _editClips = true), false),
        _ToolDef(Icons.crop_rotate_rounded, 'Recadrer', () => _tracked(_showCropSheet), _cropFill),
        _ToolDef(Icons.auto_awesome_rounded, 'Filtres', () => _tracked(() => _openLookSheet(0)), _look.filterIndex != 0),
        _ToolDef(Icons.blur_on_rounded, 'Effets', () => _tracked(() => _openLookSheet(1)), !_look.effects.isNone),
        _ToolDef(Icons.tune_rounded, 'Réglages', () => _tracked(() => _openLookSheet(2)), !_look.adjust.isNone),
        if (!desktop) _ToolDef(Icons.speed_rounded, 'Vitesse', (_clip == null || _clip!.isImage) ? () => _toast('La vitesse concerne les vidéos.') : () => _tracked(_showSpeedSheet), (_clip?.speed ?? 1.0) != 1.0),
        _ToolDef(Icons.library_music_rounded, 'Sons', _openMusicLibrary, _hasMusic),
        _ToolDef(Icons.volume_up_rounded, 'Volume', () => _tracked(_showMixerSheet), _hasMusic || _muted),
        _ToolDef(Icons.record_voice_over_rounded, 'Voix', _showVoiceSheet, _voice.isNotEmpty),
      ];

  // Outils du clip sélectionné (panneau de droite sur ordinateur)
  List<_ToolDef> _clipToolDefs() {
    final clip = _clip;
    final isVideo = clip != null && !clip.isImage;
    return [
      _ToolDef(Icons.vertical_split_rounded, 'Scinder', isVideo ? _splitAtPlayhead : null, false),
      _ToolDef(Icons.timer_rounded, 'Durée', (clip != null && clip.isImage) ? () => _tracked(_showDurationSheet) : null, false),
      _ToolDef(Icons.speed_rounded, 'Vitesse', isVideo ? () => _tracked(_showSpeedSheet) : null, (clip?.speed ?? 1.0) != 1.0),
      _ToolDef(Icons.copy_rounded, 'Dupliquer', _duplicateSelected, false),
      _ToolDef(Icons.delete_outline_rounded, 'Supprimer', () => _removeClip(_sel), false),
      _ToolDef(Icons.arrow_back_rounded, 'Avant', _sel > 0 ? () => _moveSelected(-1) : null, false),
      _ToolDef(Icons.arrow_forward_rounded, 'Après', _sel < _clips.length - 1 ? () => _moveSelected(1) : null, false),
    ];
  }

  Widget _previewArea() {
    return Stack(
      children: [
        if (!_editClips)
          Positioned(
            right: 6,
            top: 4,
            bottom: 0,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final t in _toolDefs(desktop: false))
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: t.onTap,
                      child: SizedBox(
                        width: 58,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(t.icon, size: 27, color: t.active ? ReemColors.accent : Colors.white, shadows: reemTextShadow),
                              const SizedBox(height: 3),
                              Text(
                                t.label,
                                maxLines: 1,
                                style: TextStyle(
                                  color: t.active ? ReemColors.accent : Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  shadows: reemTextShadow,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        Positioned(
          left: 14,
          top: 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
            child: Text(
              _fmt(_totalMs),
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
  }

  // Applique (ou retire) le filtre sur la vidéo de l'aperçu web, après que la vidéo est affichée
  void _scheduleLook() {
    final key = '${_clip?.id}:${jsonEncode(_look.toJson())}';
    if (_appliedLookKey == key) return;
    _appliedLookKey = key;
    final matrix = _look.matrix;
    void apply() {
      if (mounted) applyVideoLook(matrix);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    Future.delayed(const Duration(milliseconds: 500), apply);
    Future.delayed(const Duration(milliseconds: 1500), apply);
  }

  /// Contenu du cadre 9:16 : exactement ce qui sera publié (filtre, recadrage).
  Widget _frameContent(double w, double h) {
    final clip = _clip;
    if (clip == null) return const SizedBox.shrink();
    if (kIsWeb) _scheduleLook();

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
        _togglePlayback();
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
          // Web : la vidéo est un élément HTML, le filtre lui est appliqué en SVG (applyVideoLook)
          // Navigateur + vidéo : la couleur passe par le filtre SVG (vidéo HTML) ; flou et zoom n'y sont pas possibles
          ReemLookView(look: _look, applyColor: !(kIsWeb && !clip.isImage), applySpatial: !(kIsWeb && !clip.isImage), child: layout),
          Center(
            child: AspectRatio(
              aspectRatio: 9 / 16,
              child: StickerLayer(items: _stickers, onChanged: () => setState(() {})),
            ),
          ),
          Positioned(
            right: 8,
            top: 72,
            child: Column(children: [
              for (final (icon, label, pick) in [
                (Icons.text_fields_rounded, 'Texte', () => pickText(context)),
                (Icons.emoji_emotions_rounded, 'Stickers', () => pickSticker(context)),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: IconButton.filled(
                    tooltip: label,
                    style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                    onPressed: () async {
                      final added = await pick();
                      if (added != null && mounted) setState(() => _stickers.add(added));
                    },
                    icon: Icon(icon),
                  ),
                ),
            ]),
          ),
          if (!_isPlaying)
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

  // ---- Ligne de montage large ----

  String _clock(double ms) {
    final total = (ms / 1000).clamp(0, 359999).floor();
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final sec = (total % 60).toString().padLeft(2, '0');
    return '$m:$sec';
  }

  Widget _timeline({bool showClipTools = true}) {
    final views = [
      for (final c in _clips)
        TimelineClip(
          id: c.id,
          isImage: c.isImage,
          sourceMs: c.sourceMs,
          startMs: c.startMs,
          endMs: c.endMs,
          frames: c.frames,
        ),
    ];

    return Container(
      color: Colors.transparent,
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Lecture + temps
          ValueListenableBuilder<double>(
            valueListenable: _playhead,
            builder: (context, head, _) {
              final clip = _clip;
              var elapsed = 0.0;
              for (var i = 0; i < _sel && i < _clips.length; i++) {
                elapsed += _clips[i].outMs;
              }
              if (clip != null) elapsed += (head - clip.startMs).clamp(0.0, clip.lengthMs).toDouble() / clip.speed;
              return Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () {
                        final c = _clip;
                        if (c == null) return;
                        _togglePlayback();
                      },
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: const BoxDecoration(gradient: ReemColors.gradient, shape: BoxShape.circle),
                        child: Icon(_isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 22),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${_clock(elapsed)} / ${_clock(_totalMs)}',
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    if (_clips.length > 1) ...[
                      GestureDetector(
                        onTap: () {
                          _seekMusicTo(0);
                          _selectClip(0, auto: true);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(16)),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.play_arrow_rounded, color: Colors.white, size: 16),
                              SizedBox(width: 3),
                              Text('Tout lire', style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    _histButton(Icons.undo_rounded, _undoStack.isNotEmpty ? _undo : null),
                    const SizedBox(width: 6),
                    _histButton(Icons.redo_rounded, _redoStack.isNotEmpty ? _redo : null),
                    const SizedBox(width: 10),
                    Text(
                      '${_clips.length} clip${_clips.length > 1 ? 's' : ''}',
                      style: const TextStyle(color: ReemColors.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              );
            },
          ),
          // Barre de découpe : poignées larges, collées au doigt, mode précis en glissant le doigt hors de la bande
          if (_clip != null && !_clip!.isImage)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
              child: _trimStrip(_clip!),
            ),
          ValueListenableBuilder<double>(
            valueListenable: _playhead,
            builder: (context, head, _) => ClipTimeline(
              clips: views,
              selected: _sel,
              playheadMs: head,
              adding: _adding,
              minClipMs: _minClipMs,
              showHandles: false,
              onSelect: _selectClip,
              onTrim: _onTrimDrag,
              onTrimEnd: _onTrimEnd,
              onSeek: _seekTo,
              onAdd: _addMedia,
              // La piste musicale est juste sous la ligne de la vidéo
              lane: (_hasMusic && _musicSongMs > 0)
                  ? MusicLane(
                      title: _musicTitle.isEmpty ? 'Musique' : _musicTitle,
                      songMs: _musicSongMs,
                      startMs: _musicStartMs.toDouble(),
                      endMs: (_musicEndMs > _musicStartMs ? _musicEndMs : _musicSongMs.round()).toDouble(),
                      videoMs: _totalMs,
                      wave: _musicWave,
                      onChange: _onMusicRange,
                      onChangeEnd: _onMusicRangeEnd,
                    )
                  : null,
            ),
          ),
          // Outils du clip sélectionné
          if (showClipTools)
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                _clipTool(Icons.vertical_split_rounded, 'Scinder', _splitAtPlayhead),
                _clipTool(Icons.timer_rounded, 'Durée', (_clip != null && _clip!.isImage) ? () => _tracked(_showDurationSheet) : null),
                _clipTool(Icons.speed_rounded, 'Vitesse${(_clip != null && _clip!.speed != 1.0) ? ' ${_speedLabel(_clip!.speed)}' : ''}', (_clip == null || _clip!.isImage) ? null : () => _tracked(_showSpeedSheet)),
                _clipTool(Icons.delete_outline_rounded, 'Supprimer', () => _removeClip(_sel)),
                _clipTool(Icons.copy_rounded, 'Dupliquer', _duplicateSelected),
                _clipTool(Icons.arrow_back_rounded, 'Avant', _sel > 0 ? () => _moveSelected(-1) : null),
                _clipTool(Icons.arrow_forward_rounded, 'Après', _sel < _clips.length - 1 ? () => _moveSelected(1) : null),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // ANNULER / RÉTABLIR
  // ---------------------------------------------------------------------------

  final List<_Snap> _undoStack = [];
  final List<_Snap> _redoStack = [];
  _Snap? _stripBefore;

  _Snap _takeSnap() => _Snap(
        clips: [for (final c in _clips) _ClipState(c)],
        sel: _sel,
        look: _look,
        cropFill: _cropFill,
        zoom: _zoom,
        panX: _panX,
        panY: _panY,
        origVol: _origVol,
        musicVol: _musicVol,
      );

  /// À appeler juste avant une modification
  void _pushHistory([_Snap? before]) {
    _undoStack.add(before ?? _takeSnap());
    if (_undoStack.length > 60) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  /// Ouvre un panneau de réglage ; si quelque chose a changé à sa fermeture, on le range dans l'historique
  Future<void> _tracked(Future<void> Function() action) async {
    final before = _takeSnap();
    await action();
    if (!mounted) return;
    if (before.signature != _takeSnap().signature) {
      setState(() => _pushHistory(before));
    }
  }

  Future<void> _applySnap(_Snap snap) async {
    final selId = snap.clips.isEmpty ? null : snap.clips[snap.sel.clamp(0, snap.clips.length - 1)].clip.id;
    setState(() {
      _clips
        ..clear()
        ..addAll(snap.clips.map((st) {
          st.clip.startMs = st.start;
          st.clip.endMs = st.end;
          st.clip.speed = st.speed;
          return st.clip;
        }));
      _cropFill = snap.cropFill;
      _zoom = snap.zoom;
      _panX = snap.panX;
      _panY = snap.panY;
      _origVol = snap.origVol;
      _musicVol = snap.musicVol;
    });
    _lookN.value = snap.look;
    _player.setVolume(_origVol * 100);
    _musicPlayer?.setVolume(_musicVol * 100);
    final idx = _clips.indexWhere((c) => c.id == selId);
    await _selectClip(idx >= 0 ? idx : 0);
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty) return;
    final current = _takeSnap();
    final snap = _undoStack.removeLast();
    _redoStack.add(current);
    await _applySnap(snap);
    HapticFeedback.selectionClick();
  }

  Future<void> _redo() async {
    if (_redoStack.isEmpty) return;
    final current = _takeSnap();
    final snap = _redoStack.removeLast();
    _undoStack.add(current);
    await _applySnap(snap);
    HapticFeedback.selectionClick();
  }

  Widget _histButton(IconData icon, VoidCallback? onTap) {
    final on = onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: on ? Colors.white12 : Colors.white10,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 18, color: on ? Colors.white : Colors.white24),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // DÉCOUPE (TrimStrip)
  // ---------------------------------------------------------------------------

  Widget _trimStrip(_Clip clip, {VoidCallback? onChanged}) {
    return TrimStrip(
      key: ValueKey('trim_${clip.id}'),
      sourceMs: clip.sourceMs,
      startMs: clip.startMs,
      endMs: clip.endMs,
      frames: clip.frames,
      playhead: _playhead,
      minMs: _minClipMs,
      onScrubStart: () {
        _stripBefore = _takeSnap();
        if (_player.state.playing) _player.pause();
        _musicPlayer?.pause();
      },
      onScrub: (ms, isStart) {
        // Aucun montage pendant le glissement : on déplace seulement l'image affichée (au plus toutes les 90 ms)
        _playhead.value = ms;
        final now = DateTime.now().microsecondsSinceEpoch;
        if (now - _lastTrimSeekUs >= 90000) {
          _lastTrimSeekUs = now;
          _player.seek(Duration(milliseconds: ms.round()));
        }
      },
      onCommit: (start, end, movedStart) {
        final before = _stripBefore;
        _stripBefore = null;
        final changed = (start - clip.startMs).abs() > 1 || (end - clip.endMs).abs() > 1;
        if (changed && before != null) _pushHistory(before);
        setState(() {
          clip.startMs = start;
          clip.endMs = end;
        });
        onChanged?.call();
        final idx = _clips.indexOf(clip);
        if (idx == _sel) {
          _seekMusicTo(_offsetMs(idx));
          _player.seek(Duration(milliseconds: start.round()));
          _player.play();
        }
      },
      onSeek: _seekTo,
    );
  }

  // ---------------------------------------------------------------------------
  // DURÉE D'UNE PHOTO / CARTE TEXTE
  // ---------------------------------------------------------------------------

  Future<void> _showDurationSheet() {
    final clip = _clip;
    if (clip == null || !clip.isImage) return Future.value();
    const options = [3, 5, 10, 15, 30, 60];
    return _showSheet(
      title: 'Durée de la photo / du texte',
      builder: (setSheet) => Column(
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              for (final sec in options)
                GestureDetector(
                  onTap: () {
                    setState(() {
                      clip.startMs = 0;
                      clip.endMs = sec * 1000.0;
                    });
                    _seekMusicTo(_offsetMs(_sel));
                    setSheet(() {});
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    decoration: BoxDecoration(
                      gradient: (clip.lengthMs - sec * 1000).abs() < 1 ? ReemColors.gradient : null,
                      color: (clip.lengthMs - sec * 1000).abs() < 1 ? null : Colors.white10,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text('$sec s', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text('Durée actuelle : ${_fmt(clip.lengthMs)}', style: const TextStyle(color: ReemColors.textMuted, fontSize: 12)),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // VITESSE
  // ---------------------------------------------------------------------------

  String _speedLabel(double v) {
    final t = v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
    return '${t}x';
  }

  Future<void> _showSpeedSheet() {
    final clip = _clip;
    if (clip == null || clip.isImage) return Future.value();
    const speeds = [0.3, 0.5, 1.0, 1.5, 2.0, 3.0];
    return _showSheet(
      title: 'Vitesse du clip',
      builder: (setSheet) => Column(
        children: [
          Row(
            children: [
              for (final v in speeds)
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      setState(() => clip.speed = v);
                      _player.setRate(v);
                      _seekMusicTo(_timelineNowMs());
                      setSheet(() {});
                    },
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        gradient: clip.speed == v ? ReemColors.gradient : null,
                        color: clip.speed == v ? null : Colors.white10,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Center(
                        child: Text(
                          _speedLabel(v),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Durée dans ta vidéo : ${_fmt(clip.outMs)}',
            style: const TextStyle(color: ReemColors.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _clipTool(IconData icon, String label, VoidCallback? onTap) {
    final enabled = onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 72,
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: enabled ? Colors.white : Colors.white24, size: 22),
            const SizedBox(height: 3),
            Text(label, style: TextStyle(color: enabled ? Colors.white70 : Colors.white24, fontSize: 11, fontWeight: FontWeight.w600)),
          ],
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

  Future<void> _showVoiceSheet() async {
    const names = {'': 'Normale', 'baby': '👶 Bébé', 'deep': '🗿 Grosse voix', 'robot': '🤖 Robot', 'echo': '⛰️ Écho'};
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final v in names.entries)
                ChoiceChip(label: Text(v.value), selected: _voice == v.key, onSelected: (_) => Navigator.pop(ctx, v.key)),
            ]),
            const SizedBox(height: 10),
            const Text('L’effet s’entend dans la vidéo publiée ou enregistrée en brouillon, pas dans cet aperçu.', style: TextStyle(fontSize: 12)),
          ]),
        ),
      ),
    );
    if (chosen != null && mounted) setState(() => _voice = chosen);
  }

  // Volumes : son d'origine / musique
  Future<void> _showMixerSheet() {
    return _showSheet(
      title: 'Volume',
      builder: (setSheet) {
        Widget line(IconData icon, String label, double value, bool enabled, void Function(double) onChanged) {
          return Row(
            children: [
              // Toucher l'icône : couper / remettre ce son
              IconButton(
                tooltip: value > 0 ? 'Couper' : 'Activer',
                onPressed: enabled ? () => onChanged(value > 0 ? 0 : 1) : null,
                icon: Icon(
                  value > 0 ? icon : Icons.volume_off_rounded,
                  color: enabled ? Colors.white70 : Colors.white24,
                ),
              ),
              SizedBox(width: 92, child: Text(label, style: TextStyle(color: enabled ? Colors.white : Colors.white38, fontWeight: FontWeight.w600))),
              Expanded(
                child: Slider(
                  min: 0,
                  max: 1,
                  value: value,
                  activeColor: ReemColors.primary,
                  onChanged: enabled ? onChanged : null,
                ),
              ),
              SizedBox(width: 38, child: Text('${(value * 100).round()}%', style: const TextStyle(color: Colors.white70, fontSize: 12))),
            ],
          );
        }

        return Column(
          children: [
            line(Icons.videocam_rounded, 'Son d\'origine', _origVol, true, (v) {
              setState(() => _origVol = v);
              _player.setVolume(v * 100);
              _applyMute();
              setSheet(() {});
            }),
            line(Icons.music_note_rounded, 'Musique', _musicVol, _hasMusic, (v) {
              setState(() => _musicVol = v);
              _musicPlayer?.setVolume(v * 100);
              _syncMusic(_player.state.playing);
              setSheet(() {});
            }),
            if (!_hasMusic)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('Ajoute un son avec « Sons » pour régler la musique.', style: TextStyle(color: ReemColors.textMuted, fontSize: 12)),
              ),
          ],
        );
      },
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
            _trimStrip(clip, onChanged: () => setSheet(() {})),
            const SizedBox(height: 6),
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

  // Planche Filtres · Effets · Réglages : on voit le résultat en direct sur la vidéo derrière
  Future<void> _openLookSheet(int tab) {
    _lookN.value = _look;
    return showReemLookSheet(context, look: _lookN, initialTab: tab);
  }
}
