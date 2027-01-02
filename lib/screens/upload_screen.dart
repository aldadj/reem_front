import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show DeviceOrientation, HapticFeedback;
import '../services/media_access_stub.dart'
    if (dart.library.js_interop) '../services/media_access_web.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import '../services/blob_url_stub.dart'
    if (dart.library.js_interop) '../services/blob_url_web.dart';
import '../services/pending_sound.dart';
import '../services/reem_filters.dart';
import '../camera/reem_look.dart';
import '../camera/look_sheet.dart';
import '../services/web_video_look_stub.dart'
    if (dart.library.js_interop) '../services/web_video_look_web.dart';
import '../widgets/music_library_sheet.dart';

import '../services/web_media.dart';
import 'publish_launcher.dart';
import '../theme/reem_theme.dart';
import 'story_preview_screen.dart';
import 'live_screens.dart';
import 'tools_screens.dart';
import 'market_screens.dart';
import 'text_card_screen.dart';
import '../widgets/camera_carousel.dart';
import '../widgets/filter_thumb.dart';
import 'media_editor_screen.dart';
import '../services/ar_camera_stub.dart'
    if (dart.library.js_interop) '../services/ar_camera_web.dart';

enum _CaptureMode { video, photo }

/// Catégories du carrousel, les mêmes que dans la caméra des effets.
enum _LookCategory {
  favorites('Favoris'),
  all('Pour toi'),
  colors('Couleurs'),
  face('Visage'),
  world('Ambiance');

  const _LookCategory(this.label);
  final String label;
}

/// Écran de création façon TikTok.
///  - la caméra s'ouvre tout de suite (vidéo ou photo) ;
///  - en bas, une ligne avec les vidéos du téléphone (le « + » ouvre toute la galerie) ;
///  - après le tournage ou l'import, l'éditeur s'ouvre et la vidéo démarre seule.
class UploadScreen extends StatefulWidget {
  const UploadScreen({
    super.key,
    this.storyMode = false,
    this.initialFilter = 0,
    this.startOnLive = false,
  });
  final bool storyMode;

  /// Ouvre directement l'onglet LIVE de la caméra (bouton LIVE du menu)
  final bool startOnLive;

  /// Filtre présélectionné (depuis « Effets REEM »)
  final int initialFilter;

  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<UploadScreen>
    with WidgetsBindingObserver {
  int get _maxSeconds => widget.storyMode ? 30 : _durationChoice;
  static const int _maxItems = 12;
  static const _videoExtensions = {
    'mp4',
    'mov',
    'avi',
    'mkv',
    'm4v',
    '3gp',
    'webm',
  };
  static const _imageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'heic',
    'heif',
  };

  // Caméra
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  _CaptureMode _mode = _CaptureMode.video;
  bool _isInitializing = true;
  bool _isRecording = false;
  // Remplir le cadre (recadre) ou garder l'image entière. Téléphone : on remplit (comme TikTok).
  // Ordinateur (grand cadre) : image entière par défaut, donc AUCUN zoom ; le bouton permet de changer.
  bool? _fillOverride;
  bool _wide = false;
  bool get _fillFrame => _fillOverride ?? !_wide;
  Size?
  _previewSize; // taille de l'aperçu mesurée une fois : elle ne bouge plus pendant l'enregistrement
  bool _isBusy = false;
  bool _torchOn = false; // flash : torche (arrière) ou lumière d'écran (avant)
  bool _frontFlashPulse = false;
  double _zoom = 1.0;
  bool _digitalOnly = false; // pas de zoom matériel (navigateur, webcam) : zoom numérique
  double? _textCardMs; // durée de la carte texte en cours d'envoi
  double _zoomBase = 1.0;
  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _swipeDx = 0;
  bool _zoomed = false;
  Offset? _focusPoint;
  Timer? _focusTimer;
  int _seconds = 0;
  Timer? _timer;

  // Tournage par morceaux : un appui = pause, un autre appui = reprise, ✓ = terminer
  final List<String> _segPaths = [];
  final List<WebMedia> _segWeb = [];
  final List<int> _segSeconds = [];
  bool _paused = false;
  int _baseSeconds = 0; // secondes déjà filmées dans les morceaux terminés
  int get _segCount => kIsWeb ? _segWeb.length : _segPaths.length;

  // Sons, filtres en direct, minuteur
  PickedSound? _sound;
  Future<PickedSound?>? _soundDownloadFuture;
  Player? _soundPlayer;
  final List<String> _blobUrls = [];
  int _filterIndex = 0;
  // Effet de visage (lunettes, couronne…) centré sur le déclencheur ; null = un filtre de couleur est centré
  int? _arIndex;
  bool _arOpen = false;
  // Look complet (filtre + intensité + effets + ajustements) : l'aperçu se met à jour seul, sans reconstruire l'écran
  final ValueNotifier<ReemLook> _lookN = ValueNotifier<ReemLook>(ReemLook.none);
  bool _holdActive = false; // enregistrement par pression prolongée en cours
  bool _showFilters = false;
  int _timerSeconds = 0; // 0 = tout de suite, 3 ou 10 secondes
  int? _countdown;
  bool _countdownCancelled = false;
  int _durationChoice = 60; // 15 / 30 / 60 secondes
  String? _toastText;
  Timer? _toastTimer;
  final ScrollController _trayScroll = ScrollController();
  // Catégorie affichée dans le carrousel et favoris (gardés sur l'appareil)
  _LookCategory _category = _LookCategory.all;
  List<String> _favorites = [];
  // Onglets du bas : 0 LIVE · 1 CAMERA
  int _bottomTab = 1;
  bool _toolsExpanded = true;
  bool _grid = false;
  Timer? _lookTimer;

  // Navigateur : l'aperçu est un élément HTML, le filtre lui est appliqué en SVG
  Timer? _lookDebounce;
  void _applyLook() {
    if (!kIsWeb) return;
    // Anti-saccades : pendant qu'on fait défiler les filtres, le filtre SVG n'est recalculé qu'une fois le doigt posé
    _lookDebounce?.cancel();
    _lookDebounce = Timer(const Duration(milliseconds: 70), () {
      if (mounted) applyVideoLook(_lookN.value.matrix, cameraOnly: true);
    });
  }

  // Traitement (fusion, diaporama...)
  bool _isProcessing = false;
  String _processingLabel = 'Création de la vidéo…';

  // Galerie du téléphone
  AssetEntity?
  _latestAsset; // dernière photo / vidéo : miniature du bouton Galerie
  bool _galleryDenied = false;

  bool get _supportsCamera {
    return kIsWeb ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.windows;
  }

  bool get _supportsGallery {
    return !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
  }

  @override
  void initState() {
    super.initState();
    _lookN.addListener(_applyLook);
    if (!widget.storyMode) _loadFavorites();
    if (widget.startOnLive && !widget.storyMode) _bottomTab = 0;
    WidgetsBinding.instance.addObserver(this);
    if (_supportsCamera) {
      _initializeCamera();
    } else {
      _isInitializing = false;
    }
    if (_supportsGallery) _loadGallery();
    if (widget.initialFilter > 0 &&
        widget.initialFilter < ReemFilters.all.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _select(widget.initialFilter);
        _showToast(ReemFilters.all[widget.initialFilter].name);
      });
    }
    if (kIsWeb) {
      // Au retour de l'éditeur (qui retire le filtre de la page), on remet celui de la caméra
      _lookTimer = Timer.periodic(const Duration(milliseconds: 800), (_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false))
          _applyLook();
      });
    }
    // Son venant d'une vidéo du fil (« utiliser ce son »)
    final incoming = widget.storyMode ? null : PendingSound.peek();
    if (incoming != null) {
      _sound = incoming;
      _prepareSound(incoming);
      if (incoming.sourceUrl != null && incoming.bytes.isEmpty) {
        _soundDownloadFuture = _downloadPendingSound(incoming);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _toastTimer?.cancel();
    _lookTimer?.cancel();
    _focusTimer?.cancel();
    if (kIsWeb) applyVideoLook(null);
    _trayScroll.dispose();
    _lookN.removeListener(_applyLook);
    _lookN.dispose();
    _lookDebounce?.cancel();
    _liveTitle.dispose();
    _soundPlayer?.dispose();
    for (final url in _blobUrls) {
      revokeBlobUrl(url);
    }
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _soundPlayer?.pause();
    if (!_supportsCamera) return;
    if (state == AppLifecycleState.inactive) {
      _soundPlayer?.pause();
      _timer?.cancel();
      final old = _controller;
      _controller = null;
      _isRecording = false;
      _paused = _segCount > 0;
      _seconds = _segCount > 0 ? _baseSeconds : 0;
      if (mounted) setState(() {});
      old?.dispose();
    } else if (state == AppLifecycleState.resumed && _controller == null) {
      _initializeCamera();
    }
  }

  // Le son et le filtre choisis dans la caméra suivent jusqu'à l'éditeur
  Future<bool> _handoff() async {
    _soundPlayer?.pause();
    if (widget.storyMode) return true;
    var sound = _sound;
    if (sound != null && sound.bytes.isEmpty && sound.sourceUrl != null) {
      setState(() {
        _processingLabel = 'Préparation du son…';
        _isProcessing = true;
      });
      try {
        sound = await (_soundDownloadFuture ??= _downloadPendingSound(sound));
      } finally {
        if (mounted) setState(() => _isProcessing = false);
      }
      if (!mounted) return false;
      if (sound == null) {
        _showMessage(
          'Impossible de récupérer le son. Réessaie avec une autre vidéo.',
        );
        return false;
      }
      setState(() => _sound = sound);
    }
    if (sound != null) {
      PendingSound.set(sound);
    } else {
      PendingSound.clear();
    }
    PendingSound.filterIndex = _filterIndex == 0 ? null : _filterIndex;
    PendingSound.look = _lookN.value.isNone ? null : _lookN.value.toJson();
    // Image large (webcam) : l'éditeur reprend le même cadrage que l'aperçu (remplir = recadrer au centre)
    PendingSound.cropFill = _sourceLandscape ? _fillFrame : null;
    // Zoom numérique de la caméra : la vidéo publiée garde le même cadrage que l'aperçu
    if (_digitalOnly && _zoom > 1.03) {
      PendingSound.zoom = _zoom;
      PendingSound.cropFill = true;
    }
    PendingSound.imageMs = _textCardMs;
    _textCardMs = null;
    return true;
  }

  Future<void> _openWeb(List<WebMedia> media) async {
    if (!await _handoff() || !mounted) return;
    openPublishScreen(context: context, webMedia: media);
  }

  Future<void> _openNext({
    String? videoPath,
    List<String>? mediaPaths,
    Uint8List? videoBytes,
    String? fileName,
    bool isImage = false,
  }) async {
    if (!await _handoff() || !mounted) return;
    if (widget.storyMode) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => StoryPreviewScreen(
            path: videoPath,
            bytes: videoBytes,
            fileName: fileName,
            isVideo: !isImage,
          ),
        ),
      ).then((posted) {
        if (posted == true && mounted) Navigator.pop(context, true);
      });
      return;
    }
    openPublishScreen(
      context: context,
      videoPath: videoPath,
      mediaPaths: mediaPaths,
      videoBytes: videoBytes,
      fileName: fileName,
    );
  }

  Future<PickedSound?> _downloadPendingSound(PickedSound sound) async {
    final url = sound.sourceUrl;
    if (url == null || url.isEmpty) return sound;
    try {
      final response = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 120));
      if (response.statusCode != 200 ||
          response.bodyBytes.isEmpty ||
          response.bodyBytes.length > 100 * 1024 * 1024) {
        return null;
      }
      return PickedSound(
        bytes: response.bodyBytes,
        fileName: sound.fileName,
        title: sound.title,
        sourceUrl: sound.sourceUrl,
        // Le morceau REEM MUSIC doit rester lié à la vidéo publiée (titre, artiste, passage)
        trackId: sound.trackId,
        artistName: sound.artistName,
        coverUrl: sound.coverUrl,
        startMs: sound.startMs,
        endMs: sound.endMs,
        musicVolume: sound.musicVolume,
        originalVolume: sound.originalVolume,
        durationMs: sound.durationMs,
        waveform: sound.waveform,
      );
    } catch (_) {
      return null;
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------------------
  // CAMÉRA
  // ---------------------------------------------------------------------------

  /// Caméra AR (navigateur) : on libère la caméra Flutter le temps de son utilisation.
  Future<void> _openAr(String effect) async {
    if (_arOpen || _isBusy) return;
    _arOpen = true;
    try {
      await _runAr(effect);
    } finally {
      _arOpen = false;
    }
  }

  Future<void> _runAr(String effect) async {
    final old = _controller;
    setState(() {
      _controller = null;
      _isInitializing = true;
    });
    await old?.dispose();
    ({Uint8List bytes, String name})? shot;
    try {
      shot = await openArCamera(context, effect);
    } catch (_) {}
    if (!mounted) return;
    // Retour à la caméra normale : on recentre « Original »
    _select(0);
    await _initializeCamera();
    if (!mounted || shot == null) return;
    if (widget.storyMode && kIsWeb) {
      _openNext(videoBytes: shot.bytes, fileName: shot.name, isImage: shot.name.endsWith('.jpg'));
    } else if (kIsWeb) {
      _openWeb([WebMedia(shot.bytes, shot.name)]);
    } else {
      // Application : l'éditeur travaille à partir d'un fichier
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}_${shot.name}';
      await File(path).writeAsBytes(shot.bytes, flush: true);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => MediaEditorScreen(mediaPaths: [path])));
    }
  }

  Future<void> _initializeCamera() async {
    try {
      // Navigateur : caméra + micro en une seule demande (au lieu de deux fenêtres)
      await requestCameraAndMic();
      if (_cameras.isEmpty) _cameras = await availableCameras();
      if (!mounted) return;
      if (_cameras.isEmpty) {
        setState(() => _isInitializing = false);
        return;
      }

      // Meilleure qualité d'abord (1080p), sinon qualité haute si l'appareil ne la gère pas
      final description = _cameras[_cameraIndex];
      var controller = CameraController(
        description,
        kIsWeb ? ResolutionPreset.high : ResolutionPreset.veryHigh,
        enableAudio: true,
      );
      try {
        await controller.initialize();
      } catch (_) {
        await controller.dispose();
        controller = CameraController(
          description,
          ResolutionPreset.high,
          enableAudio: true,
        );
        await controller.initialize();
      }

      if (!mounted) {
        await controller.dispose();
        return;
      }
      // Le flash garde son état quand on change de caméra (torche à l'arrière, lumière d'écran à l'avant)
      try {
        final flashMode =
            !_torchOn || description.lensDirection == CameraLensDirection.front
            ? FlashMode.off
            : (_mode == _CaptureMode.photo
                  ? FlashMode.always
                  : FlashMode.torch);
        await controller.setFlashMode(flashMode);
      } catch (_) {}
      // Photo d'aperçu pour les cercles de filtres (une fois la lumière réglée)
      final shooter = controller;
      Future<void>.delayed(const Duration(milliseconds: 900), () async {
        try {
          if (!mounted || shooter.value.isRecordingVideo || shooter.value.isTakingPicture) return;
          final shot = await shooter.takePicture();
          FilterThumb.sample.value = await shot.readAsBytes();
        } catch (_) {} // sinon le dessin reste affiché
      });
      // Orientation verrouillée en portrait : l'image ne change plus de taille quand on filme
      try {
        await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      } catch (_) {}
      final raw = controller.value.previewSize;
      if (raw != null && raw.width > 0 && raw.height > 0) {
        if (kIsWeb) {
          // Navigateur : on garde l'orientation réelle (une webcam d'ordinateur est en paysage).
          // La forcer en portrait zoomait l'image de façon énorme.
          _previewSize = Size(raw.width.toDouble(), raw.height.toDouble());
        } else {
          _previewSize = Size(
            math.min(raw.width, raw.height).toDouble(),
            math.max(raw.width, raw.height).toDouble(),
          );
        }
      }

      // Zoom : bornes réelles de la caméra (pincer l'écran pour zoomer)
      _digitalOnly = false;
      try {
        _minZoom = await controller.getMinZoomLevel();
        _maxZoom = math.min(await controller.getMaxZoomLevel(), 8.0);
      } catch (_) {
        _minZoom = 1.0;
        _maxZoom = 1.0;
      }
      // Appareil sans zoom matériel : on zoome l'image à l'écran (et l'éditeur reprend ce cadrage)
      if (_maxZoom <= _minZoom + 0.01) {
        _digitalOnly = true;
        _minZoom = 1.0;
        _maxZoom = 4.0;
      }
      _zoom = _minZoom;

      setState(() {
        _controller = controller;
        _isInitializing = false;
      });
      _applyLook();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isInitializing = false);
      _showMessage('Impossible d’ouvrir la caméra : $e');
    }
  }

  Future<void> _flipCamera() async {
    if (_isRecording || _isBusy || _cameras.length < 2) return;
    _isBusy = true;
    try {
      final current = _cameras[_cameraIndex].lensDirection;
      var next = _cameras.indexWhere((c) => c.lensDirection != current);
      if (next < 0) next = (_cameraIndex + 1) % _cameras.length;

      final old = _controller;
      setState(() {
        _controller = null;
        _cameraIndex = next;
      });
      await old?.dispose();
      await _initializeCamera();
    } finally {
      _isBusy = false;
    }
  }

  bool get _sourceLandscape =>
      _previewSize != null && _previewSize!.width > _previewSize!.height;

  bool get _isFront =>
      _cameras.isNotEmpty &&
      _cameras[_cameraIndex].lensDirection == CameraLensDirection.front;

  Future<void> _setCaptureMode(_CaptureMode mode) async {
    if (mode == _mode) return;
    setState(() => _mode = mode);
    final controller = _controller;
    if (!_isFront &&
        _torchOn &&
        controller != null &&
        controller.value.isInitialized) {
      try {
        await controller.setFlashMode(
          mode == _CaptureMode.photo ? FlashMode.always : FlashMode.torch,
        );
      } catch (_) {
        if (mounted) setState(() => _torchOn = false);
      }
    }
  }

  Future<void> _toggleTorch() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final next = !_torchOn;
    HapticFeedback.selectionClick();
    // Caméra avant : pas de flash matériel, l'écran s'allume (anneau lumineux) comme sur TikTok
    if (_isFront) {
      setState(() => _torchOn = next);
      return;
    }
    try {
      // En photo, demander un flash au déclenchement. En vidéo, garder la torche allumée.
      final flashMode = !next
          ? FlashMode.off
          : (_mode == _CaptureMode.photo ? FlashMode.always : FlashMode.torch);
      await controller.setFlashMode(flashMode);
      if (mounted) setState(() => _torchOn = next);
    } catch (_) {
      _showMessage(
        kIsWeb
            ? 'Le flash arrière n\'est pas disponible dans le navigateur.'
            : 'Cette caméra n\'a pas de flash.',
      );
    }
  }

  /// Certains téléphones éteignent la torche quand l'enregistrement démarre : on la rallume.
  Future<void> _reapplyTorch() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _isFront ||
        !_torchOn)
      return;
    try {
      await controller.setFlashMode(
        _mode == _CaptureMode.photo ? FlashMode.always : FlashMode.torch,
      );
    } catch (_) {}
  }

  // ---- zoom (pincer), mise au point (toucher), filtres (balayer) ----

  void _onScaleStart(ScaleStartDetails d) {
    _zoomBase = _zoom;
    _swipeDx = 0;
    _zoomed = false;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount >= 2) {
      _zoomed = true;
      _setZoomTo(_zoomBase * d.scale);
    } else {
      _swipeDx += d.focalPointDelta.dx;
    }
  }

  void _setZoomTo(double target) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _maxZoom <= _minZoom) return;
    final z = target.clamp(_minZoom, _maxZoom).toDouble();
    if ((z - _zoom).abs() < 0.02) return;
    _zoom = z;
    if (!_digitalOnly) controller.setZoomLevel(z).catchError((_) {});
    setState(() {});
  }

  // Ordinateur : molette de la souris ou pincement du pavé tactile = zoom
  void _onPointerSignal(PointerSignalEvent e) {
    if (e is PointerScrollEvent) {
      _setZoomTo(_zoom * (e.scrollDelta.dy < 0 ? 1.1 : 1 / 1.1));
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    if (_zoomed || _isRecording || widget.storyMode || !_supportsCamera) return;
    if (_swipeDx < -70) _stepCarousel(1);
    if (_swipeDx > 70) _stepCarousel(-1);
  }

  Future<void> _focusAt(Offset p, Size size) async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        size.width <= 0 ||
        size.height <= 0)
      return;
    setState(() => _focusPoint = p);
    _focusTimer?.cancel();
    _focusTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _focusPoint = null);
    });
    final n = Offset(
      (p.dx / size.width).clamp(0.0, 1.0).toDouble(),
      (p.dy / size.height).clamp(0.0, 1.0).toDouble(),
    );
    try {
      await controller.setFocusMode(FocusMode.auto);
      await controller.setFocusPoint(n);
      await controller.setExposurePoint(n);
    } catch (_) {
      // mise au point non gérée (navigateur, certaines caméras)
    }
  }

  Future<void> _onShutterTap() async {
    // Effet de visage centré : le bouton ouvre la caméra avec cet effet
    final ar = _arIndex;
    if (ar != null) {
      await _openAr(_arEffects[ar].$1);
      return;
    }
    // Compte à rebours en cours : un appui l'annule
    if (_countdown != null) {
      _countdownCancelled = true;
      return;
    }
    if (_mode == _CaptureMode.video && !_isRecording && _timerSeconds > 0) {
      _countdownCancelled = false;
      for (var n = _timerSeconds; n > 0; n--) {
        if (!mounted || _countdownCancelled) break;
        setState(() => _countdown = n);
        HapticFeedback.selectionClick();
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      final cancelled = _countdownCancelled;
      if (mounted) setState(() => _countdown = null);
      if (cancelled || !mounted) return;
    }
    if (_mode == _CaptureMode.photo) {
      await _takePhoto();
    } else {
      await _toggleRecording();
    }
  }

  Future<void> _onShutterHoldStart() async {
    // Pression prolongée = filmer. Pas pendant un minuteur, un compte à rebours, en mode photo ou déjà en cours de tournage.
    if (_arIndex != null ||
        _mode != _CaptureMode.video ||
        _isRecording ||
        _timerSeconds > 0 ||
        _countdown != null ||
        _isBusy)
      return;
    HapticFeedback.mediumImpact();
    _holdActive = true;
    await _toggleRecording();
    // Le doigt s'est levé pendant le démarrage : on s'arrête tout de suite
    if (!_holdActive && _isRecording) await _toggleRecording();
  }

  Future<void> _onShutterHoldEnd() async {
    if (!_holdActive) return;
    _holdActive = false;
    if (_isRecording && !_isBusy) await _toggleRecording();
  }

  Future<void> _toggleRecording() async {
    if (_isBusy) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      _showMessage('Caméra non prête');
      return;
    }

    _isBusy = true;
    try {
      if (_isRecording) {
        // Story : un seul plan, on termine. Vidéo : un appui = pause.
        if (widget.storyMode) {
          await _finishRecording();
        } else {
          await _pauseRecording();
        }
      } else {
        await _startSegment(controller);
      }
    } catch (e) {
      _showMessage('Erreur caméra : $e');
    } finally {
      _isBusy = false;
    }
  }

  Future<void> _startSegment(CameraController controller) async {
    final resuming = _segCount > 0;
    await controller.startVideoRecording();
    _reapplyTorch();
    Future<void>.delayed(const Duration(milliseconds: 500), _reapplyTorch);
    if (!mounted) return;
    setState(() {
      _isRecording = true;
      _paused = false;
      if (!resuming) _seconds = 0;
      _showFilters = false;
    });
    // Le son choisi démarre avec le tournage, et reprend là où il s'était arrêté
    if (_sound != null) {
      if (!resuming)
        await _soundPlayer?.seek(Duration(milliseconds: _sound?.startMs ?? 0));
      await _soundPlayer?.play();
    }
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _seconds++);
      if (_seconds >= _maxSeconds && !_isBusy) {
        _isBusy = true;
        _finishRecording().whenComplete(() => _isBusy = false);
      }
    });
  }

  /// Arrête le morceau en cours et le range. Le son s'arrête aussi.
  Future<bool> _endSegment() async {
    _timer?.cancel();
    final controller = _controller;
    if (controller == null || !_isRecording) return false;
    _soundPlayer?.pause();
    final file = await controller.stopVideoRecording();
    final secs = math.max(1, _seconds - _baseSeconds);
    if (kIsWeb) {
      final bytes = await file.readAsBytes();
      _segWeb.add(
        WebMedia(
          bytes,
          'reem_${DateTime.now().millisecondsSinceEpoch}_${_segWeb.length}.webm',
        ),
      );
    } else {
      _segPaths.add(file.path);
    }
    _segSeconds.add(secs);
    _baseSeconds = _seconds;
    if (mounted) {
      setState(() {
        _isRecording = false;
        _paused = true;
      });
    }
    return true;
  }

  Future<void> _pauseRecording() async {
    try {
      await _endSegment();
    } catch (e) {
      if (mounted) setState(() => _isRecording = false);
      _showMessage('Erreur : $e');
    }
  }

  /// Bouton ✓ (ou durée maximale atteinte) : on passe à la fenêtre suivante avec tous les morceaux.
  Future<void> _finishRecording() async {
    try {
      if (_isRecording) await _endSegment();
    } catch (e) {
      if (mounted) setState(() => _isRecording = false);
      _showMessage('Erreur : $e');
    }
    if (_segCount == 0 || !mounted) return;
    _openSegments();
  }

  void _openSegments() {
    final webClips = List<WebMedia>.from(_segWeb);
    final paths = List<String>.from(_segPaths);
    _resetSegments();
    if (kIsWeb) {
      if (widget.storyMode) {
        _openNext(
          videoBytes: webClips.first.bytes,
          fileName: webClips.first.name,
        );
      } else {
        _openWeb(webClips);
      }
    } else if (paths.length == 1 || widget.storyMode) {
      _openNext(videoPath: paths.first);
    } else {
      _openNext(mediaPaths: paths);
    }
  }

  void _resetSegments() {
    _segPaths.clear();
    _segWeb.clear();
    _segSeconds.clear();
    _baseSeconds = 0;
    if (mounted) {
      setState(() {
        _paused = false;
        _seconds = 0;
      });
    }
  }

  /// Retire le dernier morceau filmé (pendant une pause)
  void _undoLastSegment() {
    if (_isRecording || _segCount == 0) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (kIsWeb) {
        _segWeb.removeLast();
      } else {
        _segPaths.removeLast();
      }
      final s = _segSeconds.isEmpty ? 0 : _segSeconds.removeLast();
      _baseSeconds = math.max(0, _baseSeconds - s);
      _seconds = _baseSeconds;
      if (_segCount == 0) _paused = false;
    });
    _soundPlayer?.seek(
      Duration(milliseconds: (_sound?.startMs ?? 0) + _seconds * 1000),
    );
  }

  Future<void> _confirmClose() async {
    if (_isRecording) return;
    if (_segCount == 0) {
      Navigator.of(context).pop();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ReemColors.surface,
        title: const Text('Abandonner la vidéo ?'),
        content: const Text('Les morceaux déjà filmés seront perdus.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Continuer'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Abandonner',
              style: TextStyle(color: ReemColors.like),
            ),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      _soundPlayer?.pause();
      Navigator.of(context).pop();
    }
  }

  /// TEXTE : on écrit sur un fond de couleur ; la carte devient une image, avec une musique possible
  Future<void> _openTextCard() async {
    if (_isRecording || _paused) return;
    await _soundPlayer?.pause();
    if (!mounted) return;
    final result = await Navigator.of(context).push<TextCardResult>(
      MaterialPageRoute(builder: (_) => TextCardScreen(initialSound: _sound)),
    );
    if (!mounted || result == null) return;
    if (result.sound != null && result.sound != _sound) {
      setState(() => _sound = result.sound);
    }
    _textCardMs = result.durationMs.toDouble();
    final name = 'reem_texte_${DateTime.now().millisecondsSinceEpoch}.png';
    if (kIsWeb) {
      if (widget.storyMode) {
        _openNext(videoBytes: result.bytes, fileName: name, isImage: true);
      } else {
        _openWeb([WebMedia(result.bytes, name)]);
      }
      return;
    }
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}${Platform.pathSeparator}$name';
    await File(path).writeAsBytes(result.bytes, flush: true);
    if (!mounted) return;
    if (widget.storyMode) {
      _openNext(videoPath: path, isImage: true);
    } else {
      _openNext(mediaPaths: [path]);
    }
  }

  // Photo : l'image devient une courte vidéo, modifiable comme les autres
  Future<void> _takePhoto() async {
    if (_isBusy) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      _showMessage('Caméra non prête');
      return;
    }

    _isBusy = true;
    try {
      if (_isFront && _torchOn) {
        setState(() => _frontFlashPulse = true);
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
      final picture = await controller.takePicture();
      if (mounted) setState(() => _frontFlashPulse = false);
      if (!mounted) return;
      if (kIsWeb) {
        final bytes = await picture.readAsBytes();
        if (!mounted) return;
        final name = 'reem_photo_${DateTime.now().millisecondsSinceEpoch}.jpg';
        if (widget.storyMode) {
          _openNext(videoBytes: bytes, fileName: name, isImage: true);
        } else {
          _openWeb([WebMedia(bytes, name)]);
        }
        return;
      }
      if (widget.storyMode) {
        _openNext(videoPath: picture.path, isImage: true);
        return;
      }
      // La photo arrive telle quelle dans l'éditeur (durée réglable, on peut en ajouter d'autres)
      _openNext(mediaPaths: [picture.path]);
    } catch (e) {
      if (mounted) setState(() => _frontFlashPulse = false);
      _showMessage('Photo impossible : $e');
    } finally {
      _isBusy = false;
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ---------------------------------------------------------------------------
  // SON ET FILTRES EN DIRECT
  // ---------------------------------------------------------------------------

  Future<void> _prepareSound(PickedSound sound) async {
    try {
      String source;
      if (sound.bytes.isEmpty && sound.sourceUrl != null) {
        source = sound.sourceUrl!;
      } else if (kIsWeb) {
        final url = createBlobUrl(
          sound.bytes,
          sound.fileName.toLowerCase().endsWith('.mp4')
              ? 'video/mp4'
              : 'audio/mpeg',
        );
        if (url.isEmpty) {
          _showMessage('Impossible de lire ce son.');
          return;
        }
        _blobUrls.add(url);
        source = url;
      } else {
        final dir = await getTemporaryDirectory();
        final dot = sound.fileName.lastIndexOf('.');
        final ext = dot < 0 ? 'mp3' : sound.fileName.substring(dot + 1);
        final path =
            '${dir.path}${Platform.pathSeparator}reem_cam_${DateTime.now().microsecondsSinceEpoch}.$ext';
        await File(path).writeAsBytes(sound.bytes, flush: true);
        source = Uri.file(path).toString();
      }
      final player = _soundPlayer ??= Player();
      await player.open(Media(source), play: false);
      await player.setPlaylistMode(PlaylistMode.loop);
      await player.setVolume(100);
      // Un son choisi pendant l'enregistrement se cale sur le temps déjà filmé
      if (_isRecording) {
        await player.seek(
          Duration(milliseconds: (sound.startMs) + _seconds * 1000),
        );
        await player.play();
      }
    } catch (_) {
      _showMessage('Impossible de lire ce son.');
    }
  }

  // Bibliothèque de sons (recherche) : utilisable aussi pendant l'enregistrement
  Future<void> _pickSound() async {
    final wasRecording = _isRecording;
    await _soundPlayer?.pause();
    if (!mounted) return;
    final sound = await showMusicLibrary(context);
    if (!mounted) return;
    if (sound == null) {
      if (wasRecording && _isRecording && _sound != null)
        await _soundPlayer?.play();
      return;
    }
    setState(() => _sound = sound);
    await _prepareSound(sound);
  }

  void _clearSound() {
    _soundPlayer?.pause();
    setState(() => _sound = null);
    PendingSound.clear();
  }

  void _showToast(String text) {
    _toastTimer?.cancel();
    setState(() => _toastText = text);
    _toastTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _toastText = null);
    });
  }

  // Planche Filtres · Effets · Réglages (aperçu en direct derrière)
  Future<void> _openLookSheet([int tab = 0]) {
    return showReemLookSheet(
      context,
      look: _lookN,
      initialTab: tab,
      onFilterChanged: (index) {
        if (index == _selected) return;
        setState(() {
          _filterIndex = index;
          _arIndex = null;
          if (!_itemsOf(_category).contains(index)) {
            _category = _LookCategory.all;
          }
        });
      },
    ).then((_) {
      if (mounted)
        setState(
          () {},
        ); // met à jour les pastilles « actif » de la colonne d'outils
    });
  }

  // ---------------------------------------------------------------------------
  // CARROUSEL : un élément = un filtre (sa position dans ReemFilters.all) ou, à la suite, un effet
  // ---------------------------------------------------------------------------

  static final int _filterCount = ReemFilters.all.length;

  int get _selected => _arIndex == null ? _filterIndex : _filterCount + _arIndex!;

  static int? _arOf(int item) => item < _filterCount ? null : item - _filterCount;

  static String _nameOf(int item) {
    final ar = _arOf(item);
    return ar == null ? ReemFilters.all[item].name : _arEffects[ar].$3;
  }

  // Le nom du filtre ou le code de l'effet : reste valable si l'ordre des listes change
  static String _favoriteId(int item) {
    final ar = _arOf(item);
    return ar == null ? 'f:${ReemFilters.all[item].name}' : 'ar:${_arEffects[ar].$1}';
  }

  /// « Original » est toujours présent, pour pouvoir revenir à la caméra normale.
  List<int> _itemsOf(_LookCategory category) {
    final colors = [for (var i = 0; i < _filterCount; i++) i];
    final effects = [for (var i = 0; i < _arEffects.length; i++) _filterCount + i];
    return switch (category) {
      // En boucle : filtres à droite d'« Original », effets à gauche (les lunettes d'abord)
      _LookCategory.all => [...colors, ...effects.reversed],
      _LookCategory.colors => colors,
      _LookCategory.face => [0, ...effects.take(_faceEffects)],
      _LookCategory.world => [0, ...effects.skip(_faceEffects)],
      _LookCategory.favorites => [
          0,
          ...[...colors.skip(1), ...effects].where((i) => _favorites.contains(_favoriteId(i))),
        ],
    };
  }

  void _select(int item) {
    if (item == _selected) return;
    final ar = _arOf(item);
    // Les effets s'ouvrent dans leur propre caméra : l'aperçu reste sans filtre
    final filter = ar == null ? item : 0;
    HapticFeedback.selectionClick();
    setState(() {
      _arIndex = ar;
      _filterIndex = filter;
    });
    _lookN.value = _lookN.value.copyWith(filterIndex: filter, intensity: 1.0);
  }

  // Un appui sur un effet l'ouvre directement ; en glissant, on appuie ensuite sur le déclencheur
  Future<void> _onItemTap(int item) async {
    _select(item);
    final ar = _arOf(item);
    if (ar == null) return;
    await Future<void>.delayed(const Duration(milliseconds: 260));
    if (mounted && _arIndex == ar) await _openAr(_arEffects[ar].$1);
  }

  // Glisser sur l'aperçu ou sur le déclencheur : élément suivant ou précédent
  void _stepCarousel(int step) {
    final items = _itemsOf(_category);
    final next = items.indexOf(_selected) + step;
    if (CameraCarousel.loops(items.length)) {
      _select(items[next % items.length]);
    } else if (next >= 0 && next < items.length) {
      _select(items[next]);
    }
  }

  void _setCategory(_LookCategory category) {
    if (category == _category) return;
    if (!_itemsOf(category).contains(_selected)) _select(0);
    setState(() => _category = category);
  }

  Future<void> _loadFavorites() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getStringList(_favoritesKey);
      if (mounted && saved != null) setState(() => _favorites = saved);
    } catch (_) {} // sans stockage, les favoris durent le temps de l'écran
  }

  Future<void> _toggleFavorite() async {
    final id = _favoriteId(_selected);
    setState(() {
      _favorites = _favorites.contains(id)
          ? [for (final f in _favorites) if (f != id) f]
          : [..._favorites, id];
    });
    if (!_itemsOf(_category).contains(_selected)) _select(0);
    try {
      await (await SharedPreferences.getInstance()).setStringList(_favoritesKey, _favorites);
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // GALERIE DU TÉLÉPHONE
  // ---------------------------------------------------------------------------

  Future<void> _loadGallery() async {
    try {
      final permission = await PhotoManager.requestPermissionExtend();
      if (!permission.hasAccess) {
        if (mounted) setState(() => _galleryDenied = true);
        return;
      }

      final albums = await PhotoManager.getAssetPathList(
        type: RequestType.common,
        onlyAll: true,
      );
      if (albums.isEmpty) return;

      final latest = await albums.first.getAssetListPaged(page: 0, size: 1);
      if (!mounted) return;
      setState(() {
        _galleryDenied = false;
        _latestAsset = latest.isNotEmpty ? latest.first : null;
      });
    } catch (_) {
      if (mounted) setState(() => _galleryDenied = true);
    }
  }

  Future<bool> _ensureGalleryAccess() async {
    final permission = await PhotoManager.requestPermissionExtend();
    if (permission.hasAccess) {
      if (_galleryDenied || _latestAsset == null) await _loadGallery();
      return true;
    }
    await PhotoManager.openSetting();
    return false;
  }

  // Bouton Galerie (à gauche, comme un appareil photo) : photos et vidéos du téléphone
  Future<void> _openGallery({bool multi = false}) async {
    if (_isRecording || _isProcessing) return;

    if (!_supportsGallery) {
      await _importFromFiles();
      return;
    }
    if (!await _ensureGalleryAccess() || !mounted) return;

    // Page plein écran « Récents » : s'ouvre directement sur toutes les photos et vidéos
    final result = await Navigator.of(context).push<_PickerResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => Theme(
          data: ReemTheme.dark(),
          child: _GalleryPickerPage(
            maxItems: widget.storyMode ? 1 : _maxItems,
            startMulti: multi,
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;

    if (result.useFiles) {
      await _importFromFiles();
    } else if (result.assets.isNotEmpty) {
      await _importAssets(result.assets);
    }
  }

  Future<void> _importAssets(List<AssetEntity> assets) async {
    if (_isProcessing) return;
    if (widget.storyMode) assets = assets.take(1).toList();
    setState(() {
      _processingLabel = 'Préparation…';
      _isProcessing = true;
    });
    try {
      final paths = <String>[];
      var videoCount = 0;
      for (final asset in assets) {
        final isVideo = asset.type == AssetType.video;
        final file = isVideo ? await asset.originFile : await asset.file;
        if (file != null) {
          paths.add(file.path);
          if (isVideo) videoCount++;
        }
      }
      if (paths.isEmpty) {
        _showMessage('Impossible de lire ce média.');
        return;
      }
      if (!mounted) return;

      if (widget.storyMode && videoCount == 0) {
        _openNext(videoPath: paths.first, isImage: true);
        return;
      }
      if (widget.storyMode) {
        _openNext(videoPath: paths.first);
        return;
      }

      // Tout arrive dans l'éditeur : une ligne de clips, chacun réglable, à compléter ensuite
      _openNext(mediaPaths: paths);
    } catch (e) {
      _showMessage('Import impossible : $e');
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ---------------------------------------------------------------------------
  // IMPORT PAR FICHIERS (web, ordinateur, ou autres dossiers)
  // ---------------------------------------------------------------------------

  String _extensionOf(PlatformFile file) {
    final name = file.name.toLowerCase();
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1);
  }

  Future<void> _importFromFiles() async {
    if (_isRecording || _isProcessing) return;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.media,
        allowMultiple: !widget.storyMode,
        withData: kIsWeb,
      );
      if (!mounted || result == null || result.files.isEmpty) return;

      if (kIsWeb) {
        final picked = <WebMedia>[
          for (final f in result.files)
            if (f.bytes != null && f.bytes!.isNotEmpty)
              WebMedia(f.bytes!, f.name),
        ];
        if (picked.isEmpty) {
          _showMessage('Impossible de lire le média sélectionné.');
          return;
        }

        if (widget.storyMode) {
          _openNext(
            videoBytes: picked.first.bytes,
            fileName: picked.first.name,
            isImage: picked.first.isImage,
          );
        } else {
          // Plusieurs vidéos / photos : tout arrive dans l'éditeur (ligne de clips)
          _openWeb(picked);
        }
        return;
      }

      final videos = <PlatformFile>[];
      final images = <PlatformFile>[];
      for (final file in result.files) {
        if (file.path == null) continue;
        final ext = _extensionOf(file);
        if (_videoExtensions.contains(ext)) {
          videos.add(file);
        } else if (_imageExtensions.contains(ext)) {
          images.add(file);
        }
      }

      final total = videos.length + images.length;

      if (total == 0) {
        _showMessage('Format non pris en charge.');
        return;
      }

      // Traitement spécial pour les Stories
      if (widget.storyMode) {
        final first = videos.isNotEmpty ? videos.first : images.first;

        _openNext(videoPath: first.path!, isImage: videos.isEmpty);
        return;
      }

      if (total > _maxItems) {
        _showMessage('Sélectionne $_maxItems médias maximum.');
        return;
      }

      final ordered = [
        for (final file in result.files)
          if (file.path != null &&
              (_videoExtensions.contains(_extensionOf(file)) ||
                  _imageExtensions.contains(_extensionOf(file))))
            file.path!,
      ];
      _openNext(mediaPaths: ordered);
    } catch (e) {
      _showMessage('Import impossible : $e');
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ---------------------------------------------------------------------------
  // INTERFACE
  // ---------------------------------------------------------------------------

  String _clock(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // Écran toujours sombre (caméra, montage, photo) quel que soit le thème choisi
  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ReemTheme.dark(),
      child: Builder(builder: _buildBody),
    );
  }

  Widget _buildBody(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: _framed(
        context,
        Column(
          children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  top: math.max(MediaQuery.paddingOf(context).top, 8.0),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: LayoutBuilder(
                    builder: (context, box) => _buildPreview(box.biggest),
                  ),
                ),
              ),
            ),
            _buildBottomNav(),
          ],
        ),
      ),
    );
  }

  /// Aperçu arrondi : caméra + boutons posés dessus (barre du haut, outils à droite, filtres + déclencheur)
  Widget _buildPreview(Size size) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Aperçu plein écran : un balayage à gauche / droite change de filtre
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Pincer = zoom · balayer = changer de filtre · toucher = mise au point
            onScaleStart: _onScaleStart,
            onScaleUpdate: _onScaleUpdate,
            onScaleEnd: _onScaleEnd,
            onTapUp: (d) {
              if (_showFilters) {
                setState(() => _showFilters = false);
              } else if (_supportsCamera) {
                _focusAt(d.localPosition, size);
              }
            },
            child: Listener(onPointerSignal: _onPointerSignal, child: _buildBackground()),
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
                    Color(0xCC000000),
                  ],
                  stops: [0, 0.2, 0.6, 1],
                ),
              ),
            ),
          ),
          // Grille de cadrage (règle des tiers)
          if (_grid)
            const IgnorePointer(
              child: CustomPaint(painter: _GridPainter(), size: Size.infinite),
            ),
          // Flash caméra avant : anneau lumineux autour de l'image (l'écran éclaire le visage)
          if (_isFront &&
              _torchOn &&
              (_mode == _CaptureMode.video || _frontFlashPulse))
            IgnorePointer(
              child: _frontFlashPulse
                  ? const ColoredBox(color: Color(0xFFFFF4D8))
                  : Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: const Color(0xFFFFF1D0),
                          width: 54,
                        ),
                      ),
                    ),
            ),
          // Mise au point : petit cadre là où on touche
          if (_focusPoint != null)
            Positioned(
              left: _focusPoint!.dx - 34,
              top: _focusPoint!.dy - 34,
              child: IgnorePointer(
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    border: Border.all(color: ReemColors.gold, width: 2),
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          // Niveau de zoom
          if (_zoom > _minZoom + 0.05)
            Positioned(
              left: 0,
              right: 0,
              bottom: 250,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      '${_zoom.toStringAsFixed(1)}×',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // Barre de progression tout en haut pendant l'enregistrement
          if (_isRecording)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: LinearProgressIndicator(
                value: (_seconds / _maxSeconds).clamp(0.0, 1.0),
                minHeight: 4,
                color: ReemColors.accent,
                backgroundColor: Colors.white24,
              ),
            ),
          if (_bottomTab == 0) _buildLiveOverlay(),
          Column(
            children: [
              _buildTopBar(),
              const Spacer(),
              if (_bottomTab == 1) _buildBottomArea(),
            ],
          ),
          if (_bottomTab == 1)
            Positioned(right: 10, top: 12, child: _buildSideTools()),
          // Nom du filtre qui apparaît quand on balaye
          if (_toastText != null)
            Center(
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(_toastText),
                  tween: Tween(begin: 0.7, end: 1),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutBack,
                  builder: (context, v, child) =>
                      Transform.scale(scale: v, child: child),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Text(
                      _toastText!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // Compte à rebours géant
          if (_countdown != null)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black26,
                child: Center(
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(_countdown),
                    tween: Tween(begin: 1.6, end: 1),
                    duration: const Duration(milliseconds: 600),
                    curve: Curves.easeOutCubic,
                    builder: (context, v, child) => Transform.scale(
                      scale: v,
                      child: Opacity(
                        opacity: (2 - v).clamp(0.2, 1.0),
                        child: child,
                      ),
                    ),
                    child: ShaderMask(
                      shaderCallback: (r) =>
                          ReemColors.gradient.createShader(r),
                      child: Text(
                        '$_countdown',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 170,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_isProcessing)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(
                        color: ReemColors.primary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _processingLabel,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Téléphone : plein écran. Ordinateur / grand écran : un cadre 9:16 centré (la forme d'une vidéo TikTok),
  /// avec les mêmes boutons à l'intérieur, au lieu d'étirer la caméra sur toute la fenêtre.
  Widget _framed(BuildContext context, Widget content) {
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth > 560 && box.maxWidth / box.maxHeight > 0.8;
        _wide = wide;
        if (!wide) return content;
        // Ordinateur : un grand cadre horizontal (format de la webcam), image entière, sans zoom
        final fh = math.max(320.0, box.maxHeight - 28);
        final fw = math.min(
          box.maxWidth - 40,
          math.max(fh * 9 / 16, (fh - 90) * 16 / 9),
        );
        final mq = MediaQuery.of(context);
        return Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF120A26), Color(0xFF06030F)],
            ),
          ),
          child: Center(
            child: Container(
              width: fw,
              height: fh,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                boxShadow: [
                  BoxShadow(
                    color: ReemColors.primary.withValues(alpha: 0.35),
                    blurRadius: 40,
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                // Les mesures internes (SafeArea, mise au point) se font sur le cadre, pas sur la fenêtre
                child: MediaQuery(
                  data: mq.copyWith(
                    size: Size(fw, fh),
                    padding: EdgeInsets.zero,
                    viewPadding: EdgeInsets.zero,
                  ),
                  child: ColoredBox(color: Colors.black, child: content),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBackground() {
    final controller = _controller;

    if (_isInitializing) {
      return const Center(
        child: CircularProgressIndicator(color: ReemColors.primary),
      );
    }

    if (_supportsCamera &&
        controller != null &&
        controller.value.isInitialized) {
      // Rapport largeur/hauteur figé (portrait) : on ne relit JAMAIS controller.value ici,
      // sinon l'aperçu change de taille quand l'enregistrement démarre.
      final fixed = _previewSize ?? const Size(1080, 1920);
      final ar = fixed.width / fixed.height;
      Widget preview = LayoutBuilder(
        builder: (context, box) {
          final sw = box.maxWidth;
          final sh = box.maxHeight;
          // Remplir : « cover » calculé à la main (taille >= cadre, centrée) · Entier : toute l'image visible
          final coverMode = _fillFrame || ar <= 1.0 && !kIsWeb;
          double w, h;
          if ((sw / sh > ar) == coverMode) {
            w = sw;
            h = sw / ar;
          } else {
            h = sh;
            w = sh * ar;
          }
          return SizedBox(
            width: sw,
            height: sh,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.center,
                minWidth: w,
                maxWidth: w,
                minHeight: h,
                maxHeight: h,
                child: SizedBox(
                  width: w,
                  height: h,
                  child: Transform.scale(
                    scale: _digitalOnly ? _zoom : 1.0,
                    child: CameraPreview(controller),
                  ),
                ),
              ),
            ),
          );
        },
      );
      // Couleurs, flou, zoom, vignette et grain : l'aperçu se met à jour seul quand on règle un curseur
      final basePreview = preview;
      // Le flux caméra est une texture native. L'enfermer dans un calque raster
      // mis en cache peut figer/noircir la texture après plusieurs changements
      // de ColorFilter sur certains appareils Android.
      return ValueListenableBuilder<ReemLook>(
          valueListenable: _lookN,
          builder: (_, look, __) => ReemLookView(
            look: look,
            applyColor: !kIsWeb,
            applySpatial: !kIsWeb,
            child: basePreview,
          ),
      );
    }

    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [ReemColors.violetDeep, Color(0xFF06030F)],
        ),
      ),
      child: Center(
        child: Icon(Icons.videocam_rounded, color: Colors.white38, size: 80),
      ),
    );
  }

  static const _brand = LinearGradient(
    colors: [ReemColors.primary, ReemColors.accent],
  );

  // Fond « verre » des boutons posés sur l'image (sans flou : il ralentirait l'aperçu de la caméra)
  static BoxDecoration _glass(double radius) => BoxDecoration(
        color: ReemColors.background.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      );

  Widget _buildSoundPill() {
    final has = _sound != null;
    return GestureDetector(
      onTap: _pickSound,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 210),
        padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
        decoration: _glass(26),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.music_note_rounded, color: Colors.white, size: 19),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                has
                    ? (_sound!.title.isEmpty ? 'Son choisi' : _sound!.title)
                    : 'Ajouter un son',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (has) ...[
              const SizedBox(width: 6),
              GestureDetector(
                onTap: _clearSound,
                child: const Icon(
                  Icons.close_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _isRecording ? null : _confirmClose,
            child: Container(
              width: 42,
              height: 42,
              decoration: _glass(21),
              child: const Icon(
                Icons.close_rounded,
                color: Colors.white,
                size: 25,
              ),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                if (!widget.storyMode && _supportsCamera && _bottomTab == 1)
                  _buildSoundPill(),
                if (_isRecording || _paused)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _isRecording ? ReemColors.like : Colors.black54,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_isRecording)
                          const _PulseDot()
                        else
                          const Icon(
                            Icons.pause_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                        const SizedBox(width: 7),
                        Text(
                          _clock(_seconds),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 14,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          // place réservée : les outils (retourner, flash…) sont posés à droite, au-dessus
          const SizedBox(width: 44),
        ],
      ),
    );
  }

  // Barre d'outils en verre à droite : retourner, flash, minuteur, grille…
  Widget _buildSideTools() {
    if (!_supportsCamera) return const SizedBox.shrink();
    final canFlip = !_isRecording && _cameras.length > 1;

    Widget tool(
      IconData icon,
      String tip,
      VoidCallback? onTap, {
      bool active = false,
      String? badge,
    }) {
      return Tooltip(
        message: tip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  icon,
                  size: 25,
                  color: onTap == null
                      ? Colors.white38
                      : (active ? ReemColors.accent : Colors.white),
                  shadows: reemTextShadow,
                ),
                if (badge != null)
                  Positioned(
                    right: -6,
                    bottom: -4,
                    child: Text(
                      badge,
                      style: const TextStyle(
                        color: ReemColors.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        shadows: reemTextShadow,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 5),
      decoration: _glass(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          tool(
            Icons.cameraswitch_rounded,
            'Retourner la caméra',
            canFlip ? _flipCamera : null,
          ),
          if (!widget.storyMode)
            tool(
              Icons.auto_awesome_rounded,
              'Filtres',
              () => _openLookSheet(0),
              active: _filterIndex != 0,
            ),
          if (!widget.storyMode)
            tool(
              Icons.blur_on_rounded,
              'Effets',
              () => _openLookSheet(1),
              active: !_lookN.value.effects.isNone,
            ),
          if (!widget.storyMode)
            tool(
              Icons.face_retouching_natural_rounded,
              'Beauté et réglages',
              () => _openLookSheet(2),
              active: !_lookN.value.adjust.isNone,
            ),
          if (_controller != null)
            tool(
              _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
              'Flash',
              _toggleTorch,
              active: _torchOn,
            ),
          if (_toolsExpanded && _controller != null) ...[
            Container(
              width: 22,
              height: 1,
              margin: const EdgeInsets.symmetric(vertical: 3),
              color: Colors.white30,
            ),
            if (!widget.storyMode)
              tool(
                Icons.timer_outlined,
                'Minuteur',
                _isRecording || _mode == _CaptureMode.photo
                    ? null
                    : () => setState(
                        () => _timerSeconds = _timerSeconds == 0
                            ? 3
                            : (_timerSeconds == 3 ? 10 : 0),
                      ),
                active: _timerSeconds > 0,
                badge: _timerSeconds > 0 ? '$_timerSeconds' : null,
              ),
            tool(
              Icons.grid_on_rounded,
              'Grille',
              () => setState(() => _grid = !_grid),
              active: _grid,
            ),
            if (_sourceLandscape && !_isRecording)
              tool(
                _fillFrame
                    ? Icons.crop_portrait_rounded
                    : Icons.crop_landscape_rounded,
                _fillFrame ? 'Remplir le cadre' : 'Image entière',
                () => setState(() => _fillOverride = !_fillFrame),
                active: !_fillFrame,
              ),
          ],
          if (_controller != null)
            tool(
              _toolsExpanded
                  ? Icons.keyboard_arrow_down_rounded
                  : Icons.keyboard_arrow_up_rounded,
              _toolsExpanded ? 'Réduire' : 'Plus d’outils',
              () => setState(() => _toolsExpanded = !_toolsExpanded),
            ),
        ],
      ),
    );
  }

  // Bas de l'aperçu : nom, carrousel avec le déclencheur au centre, catégories, durées
  Widget _buildBottomArea() {
    final recordingLayout = _isRecording || _paused;
    // Caché pendant le tournage, mais la place est gardée : le déclencheur ne bouge pas sous le doigt
    Widget idle(Widget child) => Visibility.maintain(
          visible: !recordingLayout,
          child: child,
        );
    final carousel = !widget.storyMode && _supportsCamera;
    return Container(
      padding: const EdgeInsets.only(top: 24, bottom: 10),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x000B0714), Color(0xB30B0714)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (carousel) idle(_buildLookName()),
          _buildShutterRow(),
          const SizedBox(height: 8),
          if (carousel) idle(_buildCategories()),
          if (_supportsCamera) idle(_buildModeSwitch()),
        ],
      ),
    );
  }

  // Nom du filtre ou de l'effet centré, avec son cœur
  Widget _buildLookName() {
    final item = _selected;
    final liked = _favorites.contains(_favoriteId(item));
    final hint = _category == _LookCategory.favorites && _itemsOf(_category).length == 1;
    return SizedBox(
      height: 40,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // même largeur que le cœur : le nom reste centré
          if (item != 0) const SizedBox(width: 40),
          Flexible(
            child: Text(
              hint ? 'Touche ♡ sur un effet pour le garder ici' : _nameOf(item),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: hint ? 13 : 16,
                fontWeight: FontWeight.w700,
                shadows: reemTextShadow,
              ),
            ),
          ),
          if (item != 0)
            SizedBox(
              width: 40,
              child: IconButton(
                padding: EdgeInsets.zero,
                tooltip: liked ? 'Retirer des favoris' : 'Ajouter aux favoris',
                onPressed: _toggleFavorite,
                icon: Icon(
                  liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: liked ? ReemColors.like : Colors.white,
                  size: 21,
                  shadows: reemTextShadow,
                ),
              ),
            ),
        ],
      ),
    );
  }

  // Petit écran : la ligne défile au lieu de déborder
  Widget _scrollLine(List<Widget> children) => Center(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: children),
        ),
      );

  Widget _buildCategories() => _scrollLine([
        for (final category in _LookCategory.values)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _setCategory(category),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                // pas les deux à la fois : la transparence ternirait le dégradé
                color: category == _category ? null : Colors.black.withValues(alpha: 0.4),
                gradient: category == _category ? _brand : null,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                category.label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ]);

  // 60s · 30s · 15s · PHOTO : un trait orange sous le choix actif
  Widget _buildModeSwitch() {
    Widget item(String label, bool selected, VoidCallback onTap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: selected ? Colors.white : Colors.white70,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  shadows: reemTextShadow,
                ),
              ),
              const SizedBox(height: 5),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: selected ? 16 : 0,
                height: 3,
                decoration: BoxDecoration(
                  color: ReemColors.accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final video = _mode == _CaptureMode.video;
    return _scrollLine([
      if (widget.storyMode)
        item('VIDÉO', video, () => _setCaptureMode(_CaptureMode.video))
      else
        for (final d in const [60, 30, 15])
          item('${d}s', video && _durationChoice == d, () {
            setState(() => _durationChoice = d);
            _setCaptureMode(_CaptureMode.video);
          }),
      item('PHOTO', !video, () => _setCaptureMode(_CaptureMode.photo)),
      item('TEXTE', false, _openTextCard),
    ]);
  }

  // Image d'un élément : l'emoji de l'effet, ou toi avec le filtre
  Widget _buildLookImage(int item, double size) {
    final ar = _arOf(item);
    if (ar == null) {
      return FilterThumb(filter: ReemFilters.all[item], index: item, size: size, circle: true);
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: Color(0xFF5A46A0), // assez clair pour les lunettes noires
        shape: BoxShape.circle,
      ),
      child: Text(
        _arEffects[ar].$2,
        textScaler: TextScaler.noScaling,
        style: TextStyle(fontSize: size * 0.5),
      ),
    );
  }

  // Effets qui suivent le visage : (code de la caméra AR, emoji, nom)
  static const _arEffects = [
    ('glasses', '🕶️', 'Lunettes'),
    ('crown', '👑', 'Couronne'),
    ('dog', '🐶', 'Chien'),
    ('love', '😍', 'Amoureux'),
    ('big', '👀', 'Grands yeux'),
    ('snow', '❄️', 'Neige'),
    ('hearts', '💜', 'Cœurs'),
    ('stars', '✨', 'Étoiles'),
  ];
  static const _faceEffects = 5; // les 5 premiers suivent le visage, les autres sont des ambiances
  static const _favoritesKey = 'camera_favorites';

  Widget _buildShutterRow() {
    final showCarousel =
        !widget.storyMode && _supportsCamera && !_isRecording && !_paused;
    return SizedBox(
      height: 96,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (showCarousel)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: CameraCarousel(
                items: _itemsOf(_category),
                selected: _selected,
                onSelected: _select,
                onTap: _onItemTap,
                itemBuilder: (item) => Semantics(
                  button: true,
                  label: _nameOf(item),
                  excludeSemantics: true,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xCCFFFFFF),
                    ),
                    child: _buildLookImage(item, 50),
                  ),
                ),
              ),
            ),
          _buildShutter(),
          // Pendant une pause : annuler le dernier morceau (gauche) et valider ✓ (droite)
          if (!widget.storyMode && _paused && !_isRecording)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 34),
                child: GestureDetector(
                  onTap: _undoLastSegment,
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.backspace_outlined,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                ),
              ),
            ),
          if (_isRecording || _paused)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 30),
                child: GestureDetector(
                  onTap: _isBusy
                      ? null
                      : () async {
                          if (_isBusy) return;
                          _isBusy = true;
                          try {
                            await _finishRecording();
                          } finally {
                            _isBusy = false;
                          }
                        },
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: const BoxDecoration(
                      color: ReemColors.like,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.check_rounded,
                      color: Colors.white,
                      size: 32,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // Déclencheur : anneau violet → orange, avec le filtre ou l'effet choisi dedans.
  // « Original » : disque rouge (vidéo) ou blanc (photo). Carré rouge pendant l'enregistrement.
  Widget _buildShutter() {
    final isPhoto = _mode == _CaptureMode.photo;
    final filming = _isRecording || _paused;
    return GestureDetector(
      onTap: _onShutterTap,
      // Pression prolongée : on filme tant que le doigt reste posé ; un simple appui garde le mode « mains libres »
      onLongPressStart: (_) => _onShutterHoldStart(),
      onLongPressEnd: (_) => _onShutterHoldEnd(),
      onLongPressCancel: () => _onShutterHoldEnd(),
      // Glisser depuis le bouton fait aussi défiler le carrousel
      onHorizontalDragEnd: filming || widget.storyMode
          ? null
          : (d) {
              final v = d.primaryVelocity ?? 0;
              if (v.abs() > 80) _stepCarousel(v < 0 ? 1 : -1);
            },
      child: Container(
        width: 90,
        height: 90,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: filming ? null : _brand,
          color: filming ? Colors.black45 : null,
          boxShadow: filming
              ? null
              : [
                  BoxShadow(
                    color: ReemColors.primary.withValues(alpha: 0.5),
                    blurRadius: 22,
                    offset: const Offset(0, 5),
                  ),
                ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (filming)
              SizedBox(
                width: 80,
                height: 80,
                child: CircularProgressIndicator(
                  value: (_seconds / _maxSeconds).clamp(0.0, 1.0),
                  strokeWidth: 5,
                  color: ReemColors.like,
                  backgroundColor: Colors.white24,
                ),
              )
            else
              const DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(dimension: 80),
              ),
            if (!filming && _selected != 0)
              _buildLookImage(_selected, 72)
            else
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: _isRecording ? 32 : (_paused ? 50 : 72),
                height: _isRecording ? 32 : (_paused ? 50 : 72),
                decoration: BoxDecoration(
                  color: isPhoto ? Colors.white : ReemColors.like,
                  border: isPhoto && !filming
                      ? Border.all(color: Colors.black26, width: 2)
                      : null,
                  borderRadius: BorderRadius.circular(_isRecording ? 9 : 36),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // Barre noire sous l'aperçu : galerie à gauche, onglets LIVE · CAMERA · CREATE au centre
  Widget _buildBottomNav() {
    Widget tab(String label, bool selected, VoidCallback? onTap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 10),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white54,
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
          ),
        ),
      );
    }

    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      color: Colors.black,
      padding: EdgeInsets.fromLTRB(18, 6, 18, math.max(bottom, 8)),
      child: SizedBox(
        height: 54,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: _buildGalleryButton(),
            ),
            // Petit écran : les onglets rétrécissent au lieu de passer sur la galerie
            Padding(
              padding: const EdgeInsets.only(left: 50),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!widget.storyMode)
                      tab(
                        'LIVE',
                        _bottomTab == 0,
                        (_isRecording || _paused)
                            ? null
                            : () => setState(() => _bottomTab = 0),
                      ),
                    tab(
                      'CAMERA',
                      _bottomTab == 1,
                      () => setState(() => _bottomTab = 1),
                    ),
                    if (!widget.storyMode)
                      tab(
                        'CREATE',
                        false,
                        (_isRecording || _paused)
                            ? null
                            : () => _openGallery(multi: true),
                      ),
                    if (!widget.storyMode)
                      tab(
                        'VENDRE',
                        false,
                        (_isRecording || _paused)
                            ? null
                            : () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const SellProductScreen(),
                                  ),
                                ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Passer en direct : la caméra est libérée pour LiveKit, puis relancée au retour
  final TextEditingController _liveTitle = TextEditingController();

  Future<void> _startLive() async {
    await goLiveFlow(
      context,
      title: _liveTitle.text.trim(),
      beforeHost: () async {
        final old = _controller;
        _controller = null;
        if (mounted) setState(() {});
        await old?.dispose();
      },
      afterHost: () async {
        if (mounted) {
          setState(() => _bottomTab = 1);
          await _initializeCamera();
        }
      },
    );
  }

  Widget _liveChip(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.14),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveOverlay() {
    return Positioned.fill(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x66000000), Color(0xCC000000)],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 84,
                  height: 84,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: ReemColors.gradient,
                  ),
                  child: const Icon(
                    Icons.sensors_rounded,
                    color: Colors.white,
                    size: 42,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'LIVE',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 34,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _liveTitle,
                  maxLength: 120,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                  decoration: InputDecoration(
                    hintText: 'Titre de ton live (facultatif)',
                    hintStyle: const TextStyle(color: Colors.white60),
                    counterText: '',
                    filled: true,
                    fillColor: Colors.white12,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(26),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                GestureDetector(
                  onTap: _startLive,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    decoration: BoxDecoration(
                      color: ReemColors.like,
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: const Text(
                      'Passer en direct',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _liveChip(
                      Icons.build_circle_outlined,
                      'Outils LIVE',
                      () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const LiveToolsScreen(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _liveChip(
                      Icons.live_tv_rounded,
                      'Lives en cours',
                      () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const LiveListScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Miniature de la dernière photo / vidéo (ouvre « Récents »)
  Widget _buildGalleryButton() {
    return GestureDetector(
      onTap: (_isRecording || _paused) ? null : () => _openGallery(),
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white, width: 2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: _latestAsset != null
              ? _AssetThumb(asset: _latestAsset!, showDuration: false)
              : const ColoredBox(
                  color: Color(0xFF1B1B1F),
                  child: Icon(
                    Icons.photo_library_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
        ),
      ),
    );
  }
}

class _PickerResult {
  const _PickerResult({this.assets = const [], this.useFiles = false});

  final List<AssetEntity> assets;
  final bool useFiles;
}

/// Miniature d'une vidéo du téléphone, avec sa durée.
class _AssetThumb extends StatefulWidget {
  const _AssetThumb({required this.asset, this.showDuration = true});

  final AssetEntity asset;
  final bool showDuration;

  @override
  State<_AssetThumb> createState() => _AssetThumbState();
}

class _AssetThumbState extends State<_AssetThumb> {
  late final Future<Uint8List?> _thumb;

  @override
  void initState() {
    super.initState();
    _thumb = widget.asset.thumbnailDataWithSize(ThumbnailSize(260, 400));
  }

  String _duration() {
    final d = widget.asset.videoDuration;
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        FutureBuilder<Uint8List?>(
          future: _thumb,
          builder: (context, snapshot) {
            final data = snapshot.data;
            if (data == null)
              return const ColoredBox(color: ReemColors.surfaceHigh);
            return Image.memory(data, fit: BoxFit.cover, gaplessPlayback: true);
          },
        ),
        if (widget.showDuration && widget.asset.type == AssetType.video)
          Positioned(
            left: 4,
            bottom: 3,
            child: Text(
              _duration(),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                shadows: reemTextShadow,
              ),
            ),
          ),
      ],
    );
  }
}

/// Galerie « Récents » (page plein écran) : Tous · Vidéos · Photos · Live Photos.
/// Un toucher importe tout de suite ; « Sélectionner » permet d'en assembler plusieurs.
class _GalleryPickerPage extends StatefulWidget {
  const _GalleryPickerPage({required this.maxItems, this.startMulti = false});

  final int maxItems;
  final bool startMulti;

  @override
  State<_GalleryPickerPage> createState() => _GalleryPickerPageState();
}

class _GalleryPickerPageState extends State<_GalleryPickerPage> {
  static const int _pageSize = 60;

  final ScrollController _scroll = ScrollController();
  final List<AssetEntity> _assets = [];
  final List<AssetEntity> _selected = [];
  List<AssetPathEntity> _albums = [];
  AssetPathEntity? _album;
  String? _albumId;
  int _tab = 0; // 0 Tous · 1 Vidéos · 2 Photos · 3 Live Photos
  late bool _multi;
  int _page = 0;
  bool _loading = false;
  bool _hasMore = true;

  bool get _hasLive => defaultTargetPlatform == TargetPlatform.iOS;
  RequestType get _type => _tab == 1
      ? RequestType.video
      : (_tab == 2 || _tab == 3)
      ? RequestType.image
      : RequestType.common;

  @override
  void initState() {
    super.initState();
    _multi = widget.startMulti && widget.maxItems > 1;
    _scroll.addListener(() {
      if (_scroll.hasClients && _scroll.position.extentAfter < 700) _loadMore();
    });
    _reload();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() {
      _assets.clear();
      _page = 0;
      _hasMore = true;
      _loading = true;
    });
    final albums = await PhotoManager.getAssetPathList(
      type: _type,
      onlyAll: false,
    );
    if (!mounted) return;
    _albums = albums;
    AssetPathEntity? pick;
    for (final a in albums) {
      if (_albumId != null && a.id == _albumId) pick = a;
    }
    if (pick == null) {
      for (final a in albums) {
        if (a.isAll) pick = a;
      }
    }
    pick ??= albums.isNotEmpty ? albums.first : null;
    _album = pick;
    _albumId = pick?.id;
    _loading = false;
    if (pick == null) {
      setState(() => _hasMore = false);
      return;
    }
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore || _album == null) return;
    _loading = true;
    try {
      var added = 0;
      while (added < 24 && _hasMore) {
        final next = await _album!.getAssetListPaged(
          page: _page,
          size: _pageSize,
        );
        if (!mounted) return;
        _page++;
        _hasMore = next.length >= _pageSize;
        final items = _tab == 3
            ? next.where((a) => a.isLivePhoto).toList()
            : next;
        added += items.length;
        setState(() => _assets.addAll(items));
      }
    } finally {
      _loading = false;
      if (mounted) setState(() {});
    }
  }

  void _onTapAsset(AssetEntity asset) {
    if (!_multi) {
      Navigator.pop(context, _PickerResult(assets: [asset]));
      return;
    }
    setState(() {
      if (_selected.contains(asset)) {
        _selected.remove(asset);
      } else if (_selected.length < widget.maxItems) {
        _selected.add(asset);
      }
    });
  }

  Widget _tabButton(String label, int index) {
    final on = _tab == index;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_tab == index) return;
          _tab = index;
          _reload();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: on ? Colors.white : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: on ? Colors.white : Colors.white54,
              fontWeight: on ? FontWeight.w800 : FontWeight.w600,
              fontSize: 15,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _album == null
        ? 'Récents'
        : (_album!.isAll ? 'Récents' : _album!.name);
    return Scaffold(
      backgroundColor: ReemColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 12, 0),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white,
                      size: 28,
                    ),
                    onPressed: () => Navigator.pop(context),
                  ),
                  PopupMenuButton<AssetPathEntity>(
                    tooltip: 'Albums',
                    color: const Color(0xFF1F1F23),
                    onSelected: (a) {
                      _albumId = a.id;
                      _reload();
                    },
                    itemBuilder: (_) => [
                      for (final a in _albums)
                        PopupMenuItem(
                          value: a,
                          child: Text(
                            a.isAll ? 'Récents' : a.name,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                    ],
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: Colors.white,
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Fichiers',
                    icon: const Icon(
                      Icons.folder_open_rounded,
                      color: Colors.white70,
                    ),
                    onPressed: () => Navigator.pop(
                      context,
                      const _PickerResult(useFiles: true),
                    ),
                  ),
                  if (widget.maxItems > 1)
                    GestureDetector(
                      onTap: () => setState(() {
                        _multi = !_multi;
                        if (!_multi) _selected.clear();
                      }),
                      child: Row(
                        children: [
                          Icon(
                            _multi
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_unchecked_rounded,
                            color: _multi ? ReemColors.primary : Colors.white70,
                            size: 22,
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            'Sélectionner',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Row(
              children: [
                _tabButton('Tous', 0),
                _tabButton('Vidéos', 1),
                _tabButton('Photos', 2),
                if (_hasLive) _tabButton('Live Photos', 3),
              ],
            ),
            Expanded(
              child: _assets.isEmpty
                  ? Center(
                      child: _loading || _hasMore
                          ? const CircularProgressIndicator()
                          : const Text(
                              'Rien à afficher ici.',
                              style: TextStyle(color: ReemColors.textMuted),
                            ),
                    )
                  : GridView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.only(top: 2, bottom: 8),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 2,
                            crossAxisSpacing: 2,
                            childAspectRatio: 0.8,
                          ),
                      itemCount: _assets.length,
                      itemBuilder: (context, index) {
                        final asset = _assets[index];
                        final order = _selected.indexOf(asset);
                        return GestureDetector(
                          onTap: () => _onTapAsset(asset),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _AssetThumb(asset: asset),
                              if (order >= 0)
                                Container(
                                  color: ReemColors.primary.withValues(
                                    alpha: 0.35,
                                  ),
                                ),
                              if (_multi)
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: Container(
                                    width: 24,
                                    height: 24,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: order >= 0
                                          ? ReemColors.primary
                                          : Colors.black38,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 1.5,
                                      ),
                                    ),
                                    child: order >= 0
                                        ? Text(
                                            '${order + 1}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          )
                                        : null,
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            if (_multi)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.pop(
                            context,
                            _PickerResult(assets: List.of(_selected)),
                          ),
                    child: Text(
                      _selected.isEmpty
                          ? 'Choisis des photos ou vidéos'
                          : 'Importer (${_selected.length})',
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Petites barres qui dansent (indique le son)
class _EqualizerBars extends StatefulWidget {
  const _EqualizerBars();

  @override
  State<_EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<_EqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 18,
      height: 16,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          double h(double phase) =>
              5 + 11 * (0.5 + 0.5 * math.sin((_c.value + phase) * 2 * math.pi));
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final p in [0.0, 0.33, 0.66])
                Container(
                  width: 4,
                  height: h(p),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Point qui clignote pendant l'enregistrement
class _PulseDot extends StatefulWidget {
  const _PulseDot();

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 0.3, end: 1.0).animate(_c),
      child: const Icon(
        Icons.fiber_manual_record,
        color: Colors.white,
        size: 13,
      ),
    );
  }
}

/// Grille de cadrage 3 x 3
class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(
        Offset(size.width * i / 3, 0),
        Offset(size.width * i / 3, size.height),
        paint,
      );
      canvas.drawLine(
        Offset(0, size.height * i / 3),
        Offset(size.width, size.height * i / 3),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
