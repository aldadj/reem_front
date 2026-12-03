import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import '../services/media_access_stub.dart'
    if (dart.library.js_interop) '../services/media_access_web.dart';
import 'package:photo_manager/photo_manager.dart';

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

class _UploadScreenState extends State<UploadScreen> with WidgetsBindingObserver {
  int get _maxSeconds => widget.storyMode ? 30 : 60;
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
  Size? _previewSize; // taille de l'aperçu mesurée une fois : elle ne bouge plus pendant l'enregistrement
  bool _isBusy = false;
  bool _torchOn = false;
  int _seconds = 0;
  Timer? _timer;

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
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_supportsCamera) return;
    if (state == AppLifecycleState.inactive) {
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

void _openNext({String? videoPath, List<String>? mediaPaths, Uint8List? videoBytes, String? fileName, bool isImage = false}) {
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

      final controller = CameraController(
        _cameras[_cameraIndex],
        ResolutionPreset.high,
        enableAudio: true,
      );
      await controller.initialize();

      if (!mounted) {
        await controller.dispose();
        return;
      }
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {}
      // Orientation verrouillée en portrait : l'image ne change plus de taille quand on filme
      try {
        await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      } catch (_) {}
      final raw = controller.value.previewSize;
      if (raw != null && raw.width > 0 && raw.height > 0) {
        _previewSize = Size(
          math.min(raw.width, raw.height).toDouble(),
          math.max(raw.width, raw.height).toDouble(),
        );
      }

      setState(() {
        _controller = controller;
        _torchOn = false;
        _isInitializing = false;
      });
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

  Future<void> _toggleTorch() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      final next = !_torchOn;
      await controller.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) setState(() => _torchOn = next);
    } catch (_) {
      _showMessage('Flash indisponible sur cette caméra.');
    }
  }

  Future<void> _onShutterTap() async {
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
        if (!mounted) return;
        setState(() {
          _isRecording = true;
          _seconds = 0;
        });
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
          openPublishScreen(context: context, webMedia: [WebMedia(bytes, name)]);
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
          openPublishScreen(context: context, webMedia: picked);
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
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildBackground(),
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xB3000000), Color(0x00000000), Color(0x00000000), Color(0xE6000000)],
                  stops: [0, 0.2, 0.58, 1],
                ),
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
      ),
    );
  }

  Widget _buildBackground() {
    final controller = _controller;

    if (_isInitializing) {
      return const Center(child: CircularProgressIndicator(color: ReemColors.primary));
    }

    if (_supportsCamera && controller != null && controller.value.isInitialized) {
      final fixed = _previewSize;
      if (fixed == null) return SizedBox.expand(child: CameraPreview(controller));

      // Remplit toujours tout l'écran (comme TikTok), avant et pendant l'enregistrement
      return ClipRect(
        child: SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            alignment: Alignment.center,
            child: SizedBox(
              width: fixed.width,
              height: fixed.height,
              child: CameraPreview(controller),
            ),
          ),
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

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: Row(
        children: [
          _glass(onTap: () => Navigator.of(context).pop(), child: const Icon(Icons.close_rounded, color: Colors.white, size: 24)),
          Expanded(
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: _isRecording
                    ? Container(
                        key: const ValueKey('rec'),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(color: ReemColors.like, borderRadius: BorderRadius.circular(20)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.fiber_manual_record, color: Colors.white, size: 12),
                            const SizedBox(width: 6),
                            Text(
                              '${_clock(_seconds)} / ${_clock(_maxSeconds)}',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                          ],
                        ),
                      )
                    : _glass(
                        key: const ValueKey('hint'),
                        circle: false,
                        size: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Text(
                          widget.storyMode ? 'Story · 30 s max' : 'Max ${_maxSeconds} s',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 44),
        ],
      ),
    );
  }

  Widget _buildSideTools() {
    if (!_supportsCamera || _controller == null) return const SizedBox.shrink();

    Widget tool(IconData icon, String label, VoidCallback? onTap, {bool active = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: GestureDetector(
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: active ? ReemColors.gradient : null,
                  color: active ? null : Colors.black.withValues(alpha: 0.38),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                ),
                child: Icon(icon, color: onTap == null ? Colors.white30 : Colors.white, size: 24),
              ),
              const SizedBox(height: 3),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600, shadows: reemTextShadow)),
            ],
          ),
        ),
      );
    }

    final canFlip = !_isRecording && _cameras.length > 1;
    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          tool(Icons.flip_camera_ios_rounded, 'Retourner', canFlip ? _flipCamera : null),
          tool(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded, 'Flash', _toggleTorch, active: _torchOn),
        ],
      ),
    );
  }

  Widget _buildBottomArea() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_supportsCamera && !kIsWeb) ...[
            _buildModeSwitch(),
            const SizedBox(height: 16),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 30),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _buildGalleryButton(),
                if (_supportsCamera) _buildShutter() else const SizedBox(width: 92),
                const SizedBox(width: 64),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeSwitch() {
    Widget option(_CaptureMode mode, String label) {
      final selected = _mode == mode;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _isRecording ? null : () => setState(() => _mode = mode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          decoration: BoxDecoration(
            gradient: selected ? ReemColors.gradient : null,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white70,
              fontWeight: FontWeight.w800,
              fontSize: 12.5,
              letterSpacing: 1,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [option(_CaptureMode.video, 'VIDÉO'), option(_CaptureMode.photo, 'PHOTO')],
      ),
    );
  }

  Widget _buildShutter() {
    final isPhoto = _mode == _CaptureMode.photo;
    return GestureDetector(
      onTap: _onShutterTap,
      child: SizedBox(
        width: 92,
        height: 92,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // anneau dégradé violet → orange (progression pendant l'enregistrement)
            Container(
              width: 92,
              height: 92,
              decoration: const BoxDecoration(shape: BoxShape.circle, gradient: ReemColors.gradient),
            ),
            Container(
              width: 84,
              height: 84,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black),
            ),
            if (_isRecording)
              SizedBox(
                width: 88,
                height: 88,
                child: CircularProgressIndicator(
                  value: (_seconds / _maxSeconds).clamp(0.0, 1.0),
                  strokeWidth: 5,
                  color: ReemColors.gold,
                  backgroundColor: Colors.white12,
                ),
              ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: _isRecording ? 34 : 70,
              height: _isRecording ? 34 : 70,
              decoration: BoxDecoration(
                color: isPhoto ? Colors.white : ReemColors.like,
                borderRadius: BorderRadius.circular(_isRecording ? 9 : 35),
              ),
              child: !_isRecording && !isPhoto
                  ? const Icon(Icons.videocam_rounded, color: Colors.white, size: 28)
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  // À gauche du déclencheur : ouvre directement la galerie (sélection multiple)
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
              decoration: BoxDecoration(
                color: Colors.black45,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: _latestAsset != null
                    ? _AssetThumb(asset: _latestAsset!, showDuration: false)
                    : const Icon(Icons.photo_library_rounded, color: Colors.white, size: 26),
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
