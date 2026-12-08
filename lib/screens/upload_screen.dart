import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show DeviceOrientation, HapticFeedback;
import '../services/media_access_stub.dart'
    if (dart.library.js_interop) '../services/media_access_web.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import '../services/blob_url_stub.dart' if (dart.library.js_interop) '../services/blob_url_web.dart';
import '../services/pending_sound.dart';
import '../services/reem_filters.dart';
import '../services/web_video_look_stub.dart' if (dart.library.js_interop) '../services/web_video_look_web.dart';
import '../widgets/music_library_sheet.dart';

import '../services/web_media.dart';
import 'publish_launcher.dart';
import '../services/video_edit_service.dart';
import '../theme/reem_theme.dart';
import 'story_preview_screen.dart';

enum _CaptureMode { video, photo }

/// Écran de création façon TikTok.
///  - la caméra s'ouvre tout de suite (vidéo ou photo) ;
///  - en bas, une ligne avec les vidéos du téléphone (le « + » ouvre toute la galerie) ;
///  - après le tournage ou l'import, l'éditeur s'ouvre et la vidéo démarre seule.
class UploadScreen extends StatefulWidget {
  const UploadScreen({super.key, this.storyMode = false});
final bool storyMode;

  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<UploadScreen> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  int get _maxSeconds => widget.storyMode ? 30 : _durationChoice;
  static const int _maxItems = 12;
  static const int _pageSize = 24;
  static const _videoExtensions = {'mp4', 'mov', 'avi', 'mkv', 'm4v', '3gp', 'webm'};
  static const _imageExtensions = {'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif'};

  final VideoEditService _videoEditService = VideoEditService();

  // Caméra
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  _CaptureMode _mode = _CaptureMode.video;
  bool _isInitializing = true;
  bool _isRecording = false;
  bool _fillFrame = true; // true : l'image remplit le cadre 9:16 (comme TikTok) · false : image entière
  Size? _previewSize; // taille de l'aperçu mesurée une fois : elle ne bouge plus pendant l'enregistrement
  bool _isBusy = false;
  bool _torchOn = false; // flash : torche (arrière) ou lumière d'écran (avant)
  double _zoom = 1.0;
  double _zoomBase = 1.0;
  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _swipeDx = 0;
  bool _zoomed = false;
  Offset? _focusPoint;
  Timer? _focusTimer;
  int _seconds = 0;
  Timer? _timer;

  // Sons, filtres en direct, minuteur
  PickedSound? _sound;
  Player? _soundPlayer;
  final List<String> _blobUrls = [];
  int _filterIndex = 0;
  bool _showFilters = false;
  int _timerSeconds = 0; // 0 = tout de suite, 3 ou 10 secondes
  int? _countdown;
  bool _countdownCancelled = false;
  int _durationChoice = 60; // 15 / 30 / 60 secondes
  String? _toastText;
  Timer? _toastTimer;
  final ScrollController _trayScroll = ScrollController();
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat();
  bool _grid = false;
  Timer? _lookTimer;

  // Navigateur : l'aperçu est un élément HTML, le filtre lui est appliqué en SVG
  void _applyLook() {
    if (!kIsWeb) return;
    applyVideoLook(ReemFilters.all[_filterIndex].matrix);
  }

  // Traitement (fusion, diaporama...)
  bool _isProcessing = false;
  String _processingLabel = 'Création de la vidéo…';

  // Galerie du téléphone
  AssetEntity? _latestAsset; // dernière photo / vidéo : miniature du bouton Galerie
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
    WidgetsBinding.instance.addObserver(this);
    if (_supportsCamera) {
      _initializeCamera();
    } else {
      _isInitializing = false;
    }
    if (_supportsGallery) _loadGallery();
    if (kIsWeb) {
      // Au retour de l'éditeur (qui retire le filtre de la page), on remet celui de la caméra
      _lookTimer = Timer.periodic(const Duration(milliseconds: 800), (_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) _applyLook();
      });
    }
    // Son venant d'une vidéo du fil (« utiliser ce son »)
    final incoming = widget.storyMode ? null : PendingSound.peek();
    if (incoming != null) {
      _sound = incoming;
      _prepareSound(incoming);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _toastTimer?.cancel();
    _lookTimer?.cancel();
    _focusTimer?.cancel();
    _spin.dispose();
    if (kIsWeb) applyVideoLook(null);
    _trayScroll.dispose();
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
      _seconds = 0;
      if (mounted) setState(() {});
      old?.dispose();
    } else if (state == AppLifecycleState.resumed && _controller == null) {
      _initializeCamera();
    }
  }

// Le son et le filtre choisis dans la caméra suivent jusqu'à l'éditeur
void _handoff() {
  _soundPlayer?.pause();
  if (widget.storyMode) return;
  final sound = _sound;
  if (sound != null) {
    PendingSound.set(sound);
  } else {
    PendingSound.clear();
  }
  PendingSound.filterIndex = _filterIndex == 0 ? null : _filterIndex;
  // Image large (webcam) : l'éditeur reprend le même cadrage que l'aperçu (remplir = recadrer au centre)
  PendingSound.cropFill = _sourceLandscape ? _fillFrame : null;
}

void _openWeb(List<WebMedia> media) {
  _handoff();
  openPublishScreen(context: context, webMedia: media);
}

void _openNext({String? videoPath, List<String>? mediaPaths, Uint8List? videoBytes, String? fileName, bool isImage = false}) {
  _handoff();
  if (widget.storyMode) {
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => StoryPreviewScreen(path: videoPath, bytes: videoBytes, fileName: fileName, isVideo: !isImage),
    )).then((posted) { if (posted == true && mounted) Navigator.pop(context, true); });
    return;
  }
  openPublishScreen(context: context, videoPath: videoPath, mediaPaths: mediaPaths, videoBytes: videoBytes, fileName: fileName);
}

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------------------
  // CAMÉRA
  // ---------------------------------------------------------------------------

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
        controller = CameraController(description, ResolutionPreset.high, enableAudio: true);
        await controller.initialize();
      }

      if (!mounted) {
        await controller.dispose();
        return;
      }
      // Le flash garde son état quand on change de caméra (torche à l'arrière, lumière d'écran à l'avant)
      try {
        await controller.setFlashMode(_torchOn && description.lensDirection != CameraLensDirection.front ? FlashMode.torch : FlashMode.off);
      } catch (_) {}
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
      try {
        _minZoom = await controller.getMinZoomLevel();
        _maxZoom = math.min(await controller.getMaxZoomLevel(), 8.0);
      } catch (_) {
        _minZoom = 1.0;
        _maxZoom = 1.0;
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

  bool get _sourceLandscape => _previewSize != null && _previewSize!.width > _previewSize!.height;

  bool get _isFront =>
      _cameras.isNotEmpty && _cameras[_cameraIndex].lensDirection == CameraLensDirection.front;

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
      await controller.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) setState(() => _torchOn = next);
    } catch (_) {
      _showMessage(kIsWeb
          ? 'Le flash arrière n\'est pas disponible dans le navigateur.'
          : 'Cette caméra n\'a pas de flash.');
    }
  }

  /// Certains téléphones éteignent la torche quand l'enregistrement démarre : on la rallume.
  Future<void> _reapplyTorch() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _isFront || !_torchOn) return;
    try {
      await controller.setFlashMode(FlashMode.torch);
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
      final controller = _controller;
      if (controller == null || !controller.value.isInitialized || _maxZoom <= _minZoom) return;
      final z = (_zoomBase * d.scale).clamp(_minZoom, _maxZoom).toDouble();
      if ((z - _zoom).abs() < 0.03) return;
      _zoom = z;
      controller.setZoomLevel(z).catchError((_) {});
      setState(() {});
    } else {
      _swipeDx += d.focalPointDelta.dx;
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    if (_zoomed || _isRecording || widget.storyMode || !_supportsCamera) return;
    if (_swipeDx < -70) _setFilter(_filterIndex + 1);
    if (_swipeDx > 70) _setFilter(_filterIndex - 1);
  }

  Future<void> _focusAt(Offset p, Size size) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || size.width <= 0 || size.height <= 0) return;
    setState(() => _focusPoint = p);
    _focusTimer?.cancel();
    _focusTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _focusPoint = null);
    });
    final n = Offset((p.dx / size.width).clamp(0.0, 1.0).toDouble(), (p.dy / size.height).clamp(0.0, 1.0).toDouble());
    try {
      await controller.setFocusMode(FocusMode.auto);
      await controller.setFocusPoint(n);
      await controller.setExposurePoint(n);
    } catch (_) {
      // mise au point non gérée (navigateur, certaines caméras)
    }
  }

  Future<void> _onShutterTap() async {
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
        await _stopRecording();
      } else {
        await controller.startVideoRecording();
        _reapplyTorch();
        Future<void>.delayed(const Duration(milliseconds: 500), _reapplyTorch);
        if (!mounted) return;
        setState(() {
          _isRecording = true;
          _seconds = 0;
          _showFilters = false;
        });
        // Le son choisi démarre avec l'enregistrement
        if (_sound != null) {
          await _soundPlayer?.seek(Duration(milliseconds: _sound?.startMs ?? 0));
          await _soundPlayer?.play();
        }
        _timer?.cancel();
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() => _seconds++);
          if (_seconds >= _maxSeconds && !_isBusy) {
            _isBusy = true;
            _stopRecording().whenComplete(() => _isBusy = false);
          }
        });
      }
    } catch (e) {
      _showMessage('Erreur caméra : $e');
    } finally {
      _isBusy = false;
    }
  }

  Future<void> _stopRecording() async {
    _timer?.cancel();
    final controller = _controller;
    if (controller == null || !_isRecording) return;

    try {
      _soundPlayer?.pause();
      final file = await controller.stopVideoRecording();
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _seconds = 0;
      });
      if (kIsWeb) {
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        final name = 'reem_${DateTime.now().millisecondsSinceEpoch}.webm';
        if (widget.storyMode) {
          _openNext(videoBytes: bytes, fileName: name);
        } else {
          // Après le tournage : même éditeur que pour la galerie
          _openWeb([WebMedia(bytes, name)]);
        }
      } else {
        _openNext( videoPath: file.path);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isRecording = false);
        _showMessage('Erreur : $e');
      }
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
      final picture = await controller.takePicture();
      if (!mounted) return;
      if (widget.storyMode) { _openNext(videoPath: picture.path, isImage: true); return; }
      // La photo arrive telle quelle dans l'éditeur (durée réglable, on peut en ajouter d'autres)
      _openNext(mediaPaths: [picture.path]);
    } catch (e) {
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
      if (kIsWeb) {
        final url = createBlobUrl(sound.bytes, sound.fileName.toLowerCase().endsWith('.mp4') ? 'video/mp4' : 'audio/mpeg');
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
        final path = '${dir.path}${Platform.pathSeparator}reem_cam_${DateTime.now().microsecondsSinceEpoch}.$ext';
        await File(path).writeAsBytes(sound.bytes, flush: true);
        source = Uri.file(path).toString();
      }
      final player = _soundPlayer ??= Player();
      await player.open(Media(source), play: false);
      await player.setPlaylistMode(PlaylistMode.loop);
      await player.setVolume(100);
      // Un son choisi pendant l'enregistrement se cale sur le temps déjà filmé
      if (_isRecording) {
        await player.seek(Duration(milliseconds: (sound.startMs) + _seconds * 1000));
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
      if (wasRecording && _isRecording && _sound != null) await _soundPlayer?.play();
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

  void _setFilter(int index, {bool toast = true}) {
    final count = ReemFilters.all.length;
    final next = (index % count + count) % count;
    if (next == _filterIndex) return;
    HapticFeedback.selectionClick();
    setState(() => _filterIndex = next);
    _applyLook();
    if (toast) _showToast(ReemFilters.all[next].name);
    if (_trayScroll.hasClients) {
      final target = (next * 74.0 - 120).clamp(0.0, _trayScroll.position.maxScrollExtent);
      _trayScroll.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    }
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

      final albums = await PhotoManager.getAssetPathList(type: RequestType.common, onlyAll: true);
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
  Future<void> _openGallery() async {
    if (_isRecording || _isProcessing) return;

    if (!_supportsGallery) {
      await _importFromFiles();
      return;
    }
    if (!await _ensureGalleryAccess() || !mounted) return;

    final result = await showModalBottomSheet<_PickerResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: ReemColors.background,
      builder: (_) => Theme(
        data: ReemTheme.dark(),
        child: _GalleryPickerSheet(maxItems: widget.storyMode ? 1 : _maxItems),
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

      if (widget.storyMode && videoCount == 0) { _openNext(videoPath: paths.first, isImage: true); return; }
      if (widget.storyMode) { _openNext(videoPath: paths.first); return; }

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
            if (f.bytes != null && f.bytes!.isNotEmpty) WebMedia(f.bytes!, f.name),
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

        _openNext(
          videoPath: first.path!,
          isImage: videos.isEmpty,
        );
        return;
      }

      if (total > _maxItems) {
        _showMessage('Sélectionne $_maxItems médias maximum.');
        return;
      }

      final ordered = [
        for (final file in result.files)
          if (file.path != null &&
              (_videoExtensions.contains(_extensionOf(file)) || _imageExtensions.contains(_extensionOf(file))))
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
      body: _framed(context, Stack(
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
                _focusAt(d.localPosition, MediaQuery.sizeOf(context));
              }
            },
            child: _buildBackground(),
          ),
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x99000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
                  stops: [0, 0.2, 0.6, 1],
                ),
              ),
            ),
          ),
          // Grille de cadrage (règle des tiers)
          if (_grid)
            const IgnorePointer(child: CustomPaint(painter: _GridPainter(), size: Size.infinite)),
          // Flash caméra avant : anneau lumineux autour de l'image (l'écran éclaire le visage)
          if (_torchOn && _isFront)
            IgnorePointer(
              child: Container(
                decoration: BoxDecoration(border: Border.all(color: const Color(0xFFFFF1D0), width: 54)),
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
              bottom: 230,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)),
                    child: Text('${_zoom.toStringAsFixed(1)}×', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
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
              child: SafeArea(
                bottom: false,
                child: LinearProgressIndicator(
                  value: (_seconds / _maxSeconds).clamp(0.0, 1.0),
                  minHeight: 4,
                  color: ReemColors.accent,
                  backgroundColor: Colors.white24,
                ),
              ),
            ),
          SafeArea(
            child: Column(
              children: [
                _buildTopBar(),
                Expanded(
                  child: Align(alignment: Alignment.centerRight, child: _buildSideTools()),
                ),
                _buildBottomArea(),
              ],
            ),
          ),
          // Nom du filtre qui apparaît quand on balaye
          if (_toastText != null)
            Center(
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(_toastText),
                  tween: Tween(begin: 0.7, end: 1),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutBack,
                  builder: (context, v, child) => Transform.scale(scale: v, child: child),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Text(
                      _toastText!,
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 0.5),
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
                    builder: (context, v, child) => Transform.scale(scale: v, child: Opacity(opacity: (2 - v).clamp(0.2, 1.0), child: child)),
                    child: ShaderMask(
                      shaderCallback: (r) => ReemColors.gradient.createShader(r),
                      child: Text(
                        '$_countdown',
                        style: const TextStyle(color: Colors.white, fontSize: 170, fontWeight: FontWeight.w900),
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
                      const CircularProgressIndicator(color: ReemColors.primary),
                      const SizedBox(height: 16),
                      Text(_processingLabel, style: const TextStyle(color: Colors.white)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      )),
    );
  }

  /// Téléphone : plein écran. Ordinateur / grand écran : un cadre 9:16 centré (la forme d'une vidéo TikTok),
  /// avec les mêmes boutons à l'intérieur, au lieu d'étirer la caméra sur toute la fenêtre.
  Widget _framed(BuildContext context, Widget content) {
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth > 560 && box.maxWidth / box.maxHeight > 0.8;
        if (!wide) return content;
        final fh = math.max(300.0, box.maxHeight - 28);
        final fw = math.min(fh * 9 / 16, box.maxWidth - 24);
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
                boxShadow: [BoxShadow(color: ReemColors.primary.withValues(alpha: 0.35), blurRadius: 40)],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                // Les mesures internes (SafeArea, mise au point) se font sur le cadre, pas sur la fenêtre
                child: MediaQuery(
                  data: mq.copyWith(size: Size(fw, fh), padding: EdgeInsets.zero, viewPadding: EdgeInsets.zero),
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
      return const Center(child: CircularProgressIndicator(color: ReemColors.primary));
    }

    if (_supportsCamera && controller != null && controller.value.isInitialized) {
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
                  child: CameraPreview(controller),
                ),
              ),
            ),
          );
        },
      );
      final filter = ReemFilters.all[_filterIndex];
      if (!kIsWeb && !filter.isNone) preview = ColorFiltered(colorFilter: filter.colorFilter, child: preview);
      return preview;
    }

    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [ReemColors.violetDeep, Color(0xFF06030F)],
        ),
      ),
      child: Center(child: Icon(Icons.videocam_rounded, color: Colors.white38, size: 80)),
    );
  }

  // Pastille « verre » semi-transparente, base de tous les boutons de la caméra
  Widget _glass({Key? key, required Widget child, double size = 44, VoidCallback? onTap, EdgeInsets? padding, bool circle = true}) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: circle ? size : null,
        height: size,
        padding: padding,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.38),
          shape: circle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: circle ? null : BorderRadius.circular(size / 2),
          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        ),
        child: child,
      ),
    );
  }

  Widget _buildSoundPill() {
    final has = _sound != null;
    return GestureDetector(
      onTap: _pickSound,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 240),
        padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              ReemColors.primary.withValues(alpha: has ? 0.75 : 0.45),
              ReemColors.accent.withValues(alpha: has ? 0.75 : 0.45),
            ],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
          boxShadow: [BoxShadow(color: ReemColors.primary.withValues(alpha: 0.35), blurRadius: 14)],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _EqualizerBars(),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                has ? (_sound!.title.isEmpty ? 'Son choisi' : _sound!.title) : 'Choisir un son',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 6),
            if (has)
              GestureDetector(
                onTap: _clearSound,
                child: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
              )
            else
              const Icon(Icons.search_rounded, color: Colors.white, size: 17),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final canFlip = _supportsCamera && !_isRecording && _cameras.length > 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _glass(
            onTap: _isRecording ? null : () => Navigator.of(context).pop(),
            child: const Icon(Icons.close_rounded, color: Colors.white, size: 24),
          ),
          Expanded(
            child: Column(
              children: [
                if (!widget.storyMode && _supportsCamera) _buildSoundPill(),
                const SizedBox(height: 8),
                if (_isRecording)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(color: ReemColors.like, borderRadius: BorderRadius.circular(20)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const _PulseDot(),
                        const SizedBox(width: 7),
                        Text(
                          _clock(_seconds),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: 0.5),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          _glass(
            onTap: canFlip ? _flipCamera : null,
            child: Icon(Icons.cameraswitch_rounded, color: canFlip ? Colors.white : Colors.white30, size: 24),
          ),
        ],
      ),
    );
  }

  // Capsule d'outils à droite : flash, minuteur, durée, grille
  Widget _buildSideTools() {
    if (!_supportsCamera || _controller == null) return const SizedBox.shrink();

    Widget tool(IconData icon, String label, VoidCallback? onTap, {bool active = false}) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: active ? ReemColors.gradient : null,
                  boxShadow: active ? [BoxShadow(color: ReemColors.primary.withValues(alpha: 0.5), blurRadius: 12)] : null,
                ),
                child: Icon(icon, color: onTap == null ? Colors.white30 : Colors.white, size: 22),
              ),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700, shadows: reemTextShadow)),
            ],
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(right: 10),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          tool(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded, 'Flash', _toggleTorch, active: _torchOn),
          if (!widget.storyMode) ...[
            tool(
              Icons.timer_rounded,
              _timerSeconds == 0 ? 'Minuteur' : '$_timerSeconds s',
              _isRecording || _mode == _CaptureMode.photo
                  ? null
                  : () => setState(() => _timerSeconds = _timerSeconds == 0 ? 3 : (_timerSeconds == 3 ? 10 : 0)),
              active: _timerSeconds > 0,
            ),
            tool(
              Icons.hourglass_bottom_rounded,
              '$_durationChoice s',
              _isRecording ? null : () => setState(() => _durationChoice = _durationChoice == 15 ? 30 : (_durationChoice == 30 ? 60 : 15)),
            ),
          ],
          tool(Icons.grid_on_rounded, 'Grille', () => setState(() => _grid = !_grid), active: _grid),
          // Webcam d'ordinateur (image large) : remplir le cadre 9:16 ou garder toute l'image
          if (_sourceLandscape && !_isRecording)
            tool(
              _fillFrame ? Icons.crop_portrait_rounded : Icons.crop_landscape_rounded,
              _fillFrame ? 'Remplir' : 'Entier',
              () => setState(() => _fillFrame = !_fillFrame),
              active: !_fillFrame,
            ),
        ],
      ),
    );
  }

  // Filtres toujours visibles au-dessus du déclencheur (touche un cercle ou balaie l'écran)
  Widget _buildFilterTray() {
    return SizedBox(
      height: 82,
      child: ListView.builder(
        controller: _trayScroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: ReemFilters.all.length,
        itemBuilder: (context, i) {
          final f = ReemFilters.all[i];
          final selected = i == _filterIndex;
          return GestureDetector(
            onTap: () => _setFilter(i, toast: false),
            child: SizedBox(
              width: 66,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: selected ? 52 : 44,
                    height: selected ? 52 : 44,
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: selected ? ReemColors.gradient : null,
                      color: selected ? null : Colors.white30,
                      boxShadow: selected ? [BoxShadow(color: ReemColors.primary.withValues(alpha: 0.6), blurRadius: 12)] : null,
                    ),
                    child: ClipOval(
                      child: ColorFiltered(
                        colorFilter: f.colorFilter,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFFFFC371), Color(0xFFE05A8A), Color(0xFF3E6FD9), Color(0xFF2AA876)],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    f.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? Colors.white : Colors.white70,
                      fontSize: 10,
                      fontWeight: selected ? FontWeight.w900 : FontWeight.w600,
                      shadows: reemTextShadow,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // Bouton rond à droite du déclencheur : choisir / changer le son (aussi pendant l'enregistrement)
  Widget _buildSoundButton() {
    final has = _sound != null;
    return GestureDetector(
      onTap: widget.storyMode ? null : _pickSound,
      child: SizedBox(
        width: 64,
        child: widget.storyMode
            ? const SizedBox.shrink()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: has ? ReemColors.gradient : null,
                      color: has ? null : Colors.black45,
                      border: Border.all(color: Colors.white.withValues(alpha: 0.55), width: 1.5),
                      boxShadow: has ? [BoxShadow(color: ReemColors.accent.withValues(alpha: 0.5), blurRadius: 14)] : null,
                    ),
                    child: const Icon(Icons.library_music_rounded, color: Colors.white, size: 26),
                  ),
                  const SizedBox(height: 4),
                  const Text('Sons', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, shadows: reemTextShadow)),
                ],
              ),
      ),
    );
  }

  Widget _buildBottomArea() {
    return Container(
      padding: const EdgeInsets.only(top: 6, bottom: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.55)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            child: !widget.storyMode && _supportsCamera && !_isRecording
                ? _buildFilterTray()
                : const SizedBox(width: double.infinity),
          ),
          if (_supportsCamera && !kIsWeb) ...[
            _buildModeSwitch(),
            const SizedBox(height: 12),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _buildGalleryButton(),
                if (_supportsCamera) _buildShutter() else const SizedBox(width: 92),
                _supportsCamera ? _buildSoundButton() : const SizedBox(width: 64),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Choix VIDÉO / PHOTO : texte qui s'illumine avec un point dégradé dessous
  Widget _buildModeSwitch() {
    Widget option(_CaptureMode mode, String label) {
      final selected = _mode == mode;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _isRecording ? null : () => setState(() => _mode = mode),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: TextStyle(
                  color: selected ? Colors.white : Colors.white60,
                  fontWeight: selected ? FontWeight.w900 : FontWeight.w700,
                  fontSize: selected ? 15 : 13,
                  letterSpacing: 1.2,
                  shadows: reemTextShadow,
                ),
                child: Text(label),
              ),
              const SizedBox(height: 4),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: selected ? 22 : 0,
                height: 4,
                decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(2)),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [option(_CaptureMode.video, 'VIDÉO'), option(_CaptureMode.photo, 'PHOTO')],
    );
  }

  // Déclencheur : anneau dégradé qui tourne, halo lumineux, point rouge qui devient carré
  Widget _buildShutter() {
    final isPhoto = _mode == _CaptureMode.photo;
    return GestureDetector(
      onTap: _onShutterTap,
      child: SizedBox(
        width: 98,
        height: 98,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: (_isRecording ? ReemColors.like : ReemColors.primary).withValues(alpha: 0.55),
                    blurRadius: _isRecording ? 26 : 22,
                    spreadRadius: 1,
                  ),
                ],
              ),
            ),
            RotationTransition(
              turns: _spin,
              child: Container(
                width: 92,
                height: 92,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: SweepGradient(
                    colors: [ReemColors.primary, Color(0xFFD56BB5), ReemColors.accent, Color(0xFFD56BB5), ReemColors.primary],
                  ),
                ),
              ),
            ),
            Container(
              width: 82,
              height: 82,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF0E0A18)),
            ),
            if (_isRecording)
              SizedBox(
                width: 88,
                height: 88,
                child: CircularProgressIndicator(
                  value: (_seconds / _maxSeconds).clamp(0.0, 1.0),
                  strokeWidth: 5,
                  color: Colors.white,
                  backgroundColor: Colors.white12,
                ),
              ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: _isRecording ? 32 : 68,
              height: _isRecording ? 32 : 68,
              decoration: BoxDecoration(
                color: isPhoto ? Colors.white : ReemColors.like,
                borderRadius: BorderRadius.circular(_isRecording ? 9 : 34),
              ),
              child: !_isRecording && !isPhoto
                  ? const Icon(Icons.videocam_rounded, color: Colors.white, size: 30)
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  // À gauche du déclencheur : galerie (photos et vidéos du téléphone)
  Widget _buildGalleryButton() {
    return GestureDetector(
      onTap: _isRecording ? null : _openGallery,
      child: SizedBox(
        width: 64,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 54,
              height: 54,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                gradient: ReemColors.gradient,
                borderRadius: BorderRadius.circular(16),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: _latestAsset != null
                    ? _AssetThumb(asset: _latestAsset!, showDuration: false)
                    : const ColoredBox(
                        color: Color(0xFF0E0A18),
                        child: Icon(Icons.photo_library_rounded, color: Colors.white, size: 26),
                      ),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Galerie',
              style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, shadows: reemTextShadow),
            ),
          ],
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
            if (data == null) return const ColoredBox(color: ReemColors.surfaceHigh);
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

/// Galerie complète : photos et vidéos du téléphone, défilement infini,
/// sélection de plusieurs éléments (assemblés dans l'ordre).
class _GalleryPickerSheet extends StatefulWidget {
  const _GalleryPickerSheet({required this.maxItems});

  final int maxItems;

  @override
  State<_GalleryPickerSheet> createState() => _GalleryPickerSheetState();
}

class _GalleryPickerSheetState extends State<_GalleryPickerSheet> {
  static const int _pageSize = 60;

  final ScrollController _scroll = ScrollController();
  final List<AssetEntity> _assets = [];
  final List<AssetEntity> _selected = [];
  AssetPathEntity? _album;
  RequestType _type = RequestType.common;
  int _page = 0;
  bool _loading = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.hasClients && _scroll.position.extentAfter < 600) _loadMore();
    });
    _loadType(RequestType.common);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadType(RequestType type) async {
    setState(() {
      _type = type;
      _assets.clear();
      _page = 0;
      _hasMore = true;
      _loading = true;
    });
    final albums = await PhotoManager.getAssetPathList(type: type, onlyAll: true);
    if (!mounted) return;
    _album = albums.isNotEmpty ? albums.first : null;
    _loading = false;
    if (_album == null) {
      setState(() => _hasMore = false);
      return;
    }
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore || _album == null) return;
    _loading = true;
    try {
      final next = await _album!.getAssetListPaged(page: _page, size: _pageSize);
      if (!mounted) return;
      setState(() {
        _assets.addAll(next);
        _page++;
        _hasMore = next.length >= _pageSize;
      });
    } finally {
      _loading = false;
    }
  }

  void _toggle(AssetEntity asset) {
    setState(() {
      if (_selected.contains(asset)) {
        _selected.remove(asset);
      } else if (widget.maxItems == 1) {
        _selected..clear()..add(asset);
      } else if (_selected.length < widget.maxItems) {
        _selected.add(asset);
      }
    });
  }

  Widget _chip(String label, RequestType type) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: _type == type,
        selectedColor: ReemColors.primary,
        backgroundColor: ReemColors.surface,
        labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
        side: BorderSide.none,
        onSelected: (_) => _loadType(type),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
              const Expanded(
                child: Text(
                  'Galerie',
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, const _PickerResult(useFiles: true)),
                child: const Text('Fichiers…'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: Row(
            children: [
              _chip('Tout', RequestType.common),
              _chip('Vidéos', RequestType.video),
              _chip('Photos', RequestType.image),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Touche pour sélectionner. Plusieurs médias sont assemblés dans l’ordre.',
              style: TextStyle(color: ReemColors.textMuted, fontSize: 12.5),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _assets.isEmpty
              ? Center(
                  child: _loading || _hasMore
                      ? const CircularProgressIndicator()
                      : const Text('Rien à afficher ici.', style: TextStyle(color: ReemColors.textMuted)),
                )
              : GridView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(2),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 2,
                    crossAxisSpacing: 2,
                    childAspectRatio: 0.78,
                  ),
                  itemCount: _assets.length,
                  itemBuilder: (context, index) {
                    final asset = _assets[index];
                    final order = _selected.indexOf(asset);
                    return GestureDetector(
                      onTap: () => _toggle(asset),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _AssetThumb(asset: asset),
                          if (order >= 0) Container(color: ReemColors.primary.withValues(alpha: 0.35)),
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              width: 24,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: order >= 0 ? ReemColors.primary : Colors.black38,
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 1.5),
                              ),
                              child: order >= 0
                                  ? Text(
                                      '${order + 1}',
                                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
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
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _selected.isEmpty
                    ? null
                    : () => Navigator.pop(context, _PickerResult(assets: List.of(_selected))),
                child: Text(_selected.isEmpty ? 'Choisis une photo ou une vidéo' : 'Importer (${_selected.length})'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}


/// Petites barres qui dansent (indique le son)
class _EqualizerBars extends StatefulWidget {
  const _EqualizerBars();

  @override
  State<_EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<_EqualizerBars> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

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
          double h(double phase) => 5 + 11 * (0.5 + 0.5 * math.sin((_c.value + phase) * 2 * math.pi));
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final p in [0.0, 0.33, 0.66])
                Container(width: 4, height: h(p), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2))),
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

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 0.3, end: 1.0).animate(_c),
      child: const Icon(Icons.fiber_manual_record, color: Colors.white, size: 13),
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
      canvas.drawLine(Offset(size.width * i / 3, 0), Offset(size.width * i / 3, size.height), paint);
      canvas.drawLine(Offset(0, size.height * i / 3), Offset(size.width, size.height * i / 3), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
