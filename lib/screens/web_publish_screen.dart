import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../services/app_settings.dart';
import '../services/auth_service.dart';
import '../services/session_manager.dart';
import '../services/story_service.dart';
import '../utils/media_url.dart';
import '../theme/reem_theme.dart';
import '../widgets/publish_form.dart';

/// Publication depuis le navigateur : fichier choisi + formulaire (titre, description, visibilité).
class WebPublishScreen extends StatefulWidget {
  final Uint8List videoBytes;
  final String fileName;
  final bool startAtForm; // vient de l'éditeur : on saute l'aperçu et on va au formulaire

  const WebPublishScreen({
    super.key,
    required this.videoBytes,
    required this.fileName,
    this.startAtForm = false,
  });

  @override
  State<WebPublishScreen> createState() => _WebPublishScreenState();
}

class _WebPublishScreenState extends State<WebPublishScreen> {
  final TextEditingController _descriptionController = TextEditingController();
  final SessionManager _sessionManager = SessionManager();

  String _visibility = AppSettings.instance.defaultVisibility;
  bool _isSending = false;
  late bool _formStep = widget.startAtForm; // false : aperçu façon TikTok · true : formulaire final
  bool _storyBusy = false;

  Player? _player;
  VideoController? _videoController;
  bool _isPlaying = false;

  final int _maxVideoBytes = 100 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _initPreview();
  }

  /// Aperçu de la vidéo choisie (si le navigateur n'arrive pas à la lire, on affiche une carte de remplacement).
  Future<void> _initPreview() async {
    // Au-delà de 60 Mo, on évite de charger la vidéo en mémoire juste pour l'aperçu
    if (widget.videoBytes.isEmpty || widget.videoBytes.length > 60 * 1024 * 1024) return;
    try {
      final player = Player();
      final controller = VideoController(player);
      _player = player;
      _videoController = controller;
      player.stream.playing.listen((playing) {
        if (mounted) setState(() => _isPlaying = playing);
      });
      await player.setPlaylistMode(PlaylistMode.loop);
      final uri = Uri.dataFromBytes(widget.videoBytes, mimeType: _getMimeType(widget.fileName));
      await player.open(Media(uri.toString()), play: true);
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Aperçu indisponible : $e');
    }
  }

  // Retour depuis le formulaire : vers l'aperçu, ou vers l'éditeur s'il nous a ouverts
  void _backFromForm() {
    if (widget.startAtForm) {
      Navigator.of(context).pop(false);
    } else {
      setState(() => _formStep = false);
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes o';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} Ko';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} Mo';
  }

  String _getMimeType(String fileName) {
    final extension = fileName.split('.').last.toLowerCase();
    switch (extension) {
      case 'mp4':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'avi':
        return 'video/x-msvideo';
      case 'mkv':
        return 'video/x-matroska';
      case 'webm':
        return 'video/webm';
      default:
        return 'application/octet-stream';
    }
  }

  Future<void> _publishVideo() async {
    if (_isSending) return;

    final description = _descriptionController.text.trim();
    if (widget.videoBytes.isEmpty) {
      _showMessage('La vidéo est vide ou invalide.');
      return;
    }
    if (widget.videoBytes.length > _maxVideoBytes) {
      _showMessage('La vidéo dépasse la taille maximale de 100 Mo.');
      return;
    }

    final token = _sessionManager.authToken;
    if (token == null || token.isEmpty) {
      _showMessage('Tu dois être connecté pour publier une vidéo.');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _isSending = true);

    try {
      final request = http.MultipartRequest('POST', Uri.parse('${AuthService.baseUrl}/videos'));
      request.headers['Authorization'] = 'Bearer $token';
      request.headers['Accept'] = 'application/json';

      if (description.isNotEmpty) {
        request.fields['title'] = titleFromCaption(description);
        request.fields['description'] = description;
      }
      request.fields['visibility'] = _visibility;

      request.files.add(
        http.MultipartFile.fromBytes(
          'video',
          widget.videoBytes,
          filename: widget.fileName,
          contentType: MediaType.parse(_getMimeType(widget.fileName)),
        ),
      );

      final streamed = await request.send();
      final response = await http.Response.fromStream(streamed);

      if (response.statusCode == 200 || response.statusCode == 201) {
        if (!mounted) return;
        setState(() => _isSending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Vidéo publiée avec succès !')),
        );
        Navigator.pop(context, true);
        return;
      }

      if (!mounted) return;
      setState(() => _isSending = false);
      _showMessage(parsePublishError(response.body));
    } catch (e) {
      debugPrint('Erreur publication web : $e');
      if (!mounted) return;
      setState(() => _isSending = false);
      _showMessage('Erreur lors de la publication. Vérifie ta connexion.');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    _player?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // STORY
  // ---------------------------------------------------------------------------

  Future<void> _postAsStory() async {
    if (_storyBusy || _isSending) return;
    if (widget.videoBytes.length > 50 * 1024 * 1024) {
      _showMessage('Cette vidéo est trop lourde pour une story (50 Mo maximum).');
      return;
    }
    setState(() => _storyBusy = true);
    await _player?.pause();
    final error = await StoryService().create(bytes: widget.videoBytes, fileName: widget.fileName);
    if (!mounted) return;
    setState(() => _storyBusy = false);
    if (error == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Story publiée !')));
      Navigator.pop(context, true);
    } else {
      _showMessage(error);
    }
  }

  // ---------------------------------------------------------------------------
  // INTERFACE
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // Écran toujours sombre, comme le reste de la création de vidéo
    return Theme(
      data: ReemTheme.dark(),
      child: Builder(builder: (context) => _formStep ? _buildFormStep(context) : _buildPreviewStep(context)),
    );
  }

  void _togglePlay() {
    final player = _player;
    if (player == null) return;
    _isPlaying ? player.pause() : player.play();
  }

  Widget _previewSurface({BoxFit fit = BoxFit.contain}) {
    final controller = _videoController;
    if (controller == null) {
      return Container(
        color: const Color(0xFF111111),
        alignment: Alignment.center,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.movie_rounded, color: Colors.white54, size: 56),
            SizedBox(height: 10),
            Text('Vidéo prête à être publiée', style: TextStyle(color: Colors.white60)),
          ],
        ),
      );
    }
    return Container(
      color: const Color(0xFF111111),
      child: Video(controller: controller, controls: NoVideoControls, fit: fit),
    );
  }

  /// Étape 1 : aperçu plein cadre, « Ta story » et « Suivant » (façon TikTok).
  Widget _buildPreviewStep(BuildContext context) {
    final user = _sessionManager.currentUser;
    final photo = absoluteMediaUrl(user?['profile_photo_path']?.toString());

    return Scaffold(
      backgroundColor: const Color(0xFF06030F),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Stack(
              children: [
                Positioned.fill(
                  top: 62,
                  bottom: 86,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _togglePlay,
                            child: _previewSurface(),
                          ),
                          if (_videoController != null && !_isPlaying)
                            IgnorePointer(
                              child: Center(
                                child: Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 44),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  top: 8,
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                          child: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 260),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: Colors.white12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.movie_rounded, color: ReemColors.accent, size: 17),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    '${widget.fileName} · ${_formatBytes(widget.videoBytes.length)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 42),
                    ],
                  ),
                ),
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 12,
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: _storyBusy ? null : _postAsStory,
                          child: Container(
                            height: 54,
                            decoration: BoxDecoration(
                              color: ReemColors.surfaceHigh,
                              borderRadius: BorderRadius.circular(28),
                              border: Border.all(color: Colors.white24),
                            ),
                            child: _storyBusy
                                ? const Center(
                                    child: SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                                    ),
                                  )
                                : Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: const BoxDecoration(gradient: ReemColors.gradient, shape: BoxShape.circle),
                                        child: CircleAvatar(
                                          radius: 14,
                                          backgroundColor: ReemColors.surface,
                                          backgroundImage: photo != null ? NetworkImage(photo) : null,
                                          child: photo == null
                                              ? const Icon(Icons.person_rounded, color: Colors.white70, size: 16)
                                              : null,
                                        ),
                                      ),
                                      const SizedBox(width: 9),
                                      const Text(
                                        'Ta story',
                                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15.5),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: GestureDetector(
                          onTap: _storyBusy
                              ? null
                              : () {
                                  _player?.pause();
                                  setState(() => _formStep = true);
                                },
                          child: Container(
                            height: 54,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              gradient: ReemColors.gradient,
                              borderRadius: BorderRadius.circular(28),
                              boxShadow: [
                                BoxShadow(color: ReemColors.primary.withValues(alpha: 0.4), blurRadius: 16, offset: const Offset(0, 4)),
                              ],
                            ),
                            child: const Text(
                              'Suivant',
                              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Étape 2 : description + visibilité, bouton Publier fixé en bas.
  Widget _buildFormStep(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isSending) _backFromForm();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF06030F),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const Text('Nouvelle publication', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          centerTitle: true,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white),
            onPressed: _isSending ? null : _backFromForm,
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          PublishForm(
                            captionController: _descriptionController,
                            visibility: _visibility,
                            enabled: !_isSending,
                            cover: _smallPreview(),
                            onVisibilityChanged: (value) => setState(() => _visibility = value),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              const Icon(Icons.movie_creation_outlined, color: Colors.white54, size: 16),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '${widget.fileName} · ${_formatBytes(widget.videoBytes.length)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white54, fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                          if (_isSending) ...[
                            const SizedBox(height: 18),
                            const ClipRRect(
                              borderRadius: BorderRadius.all(Radius.circular(4)),
                              child: LinearProgressIndicator(minHeight: 5),
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'Publication en cours… ne ferme pas cette page.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: ReemColors.textSecondary),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _isSending ? null : _backFromForm,
                            icon: const Icon(Icons.arrow_back_rounded, size: 20),
                            label: const Text('Retour'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: _isSending ? null : ReemColors.gradient,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: ElevatedButton.icon(
                              onPressed: _isSending ? null : _publishVideo,
                              icon: const Icon(Icons.publish_rounded),
                              label: Text(_isSending ? 'Publication…' : 'Publier'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.transparent,
                                shadowColor: Colors.transparent,
                                disabledBackgroundColor: ReemColors.surfaceHigh,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _smallPreview() {
    return GestureDetector(
      onTap: _togglePlay,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(width: 96, height: 134, child: _previewSurface(fit: BoxFit.cover)),
      ),
    );
  }
}
