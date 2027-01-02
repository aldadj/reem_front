import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../services/auth_service.dart';
import '../services/session_manager.dart';

/// Duo : on se filme pendant que la vidéo d'origine joue à côté.
class DuoScreen extends StatefulWidget {
  const DuoScreen({super.key, required this.videoId, required this.videoUrl});
  final int videoId;
  final String videoUrl;

  @override
  State<DuoScreen> createState() => _DuoScreenState();
}

class _DuoScreenState extends State<DuoScreen> {
  final _player = Player();
  late final _controller = VideoController(_player);
  CameraController? _camera;
  Timer? _timer;
  bool _recording = false, _sending = false;
  int _seconds = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _player.open(Media(widget.videoUrl), play: false);
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      final front = cameras.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => cameras.first);
      final camera = CameraController(front, ResolutionPreset.medium, enableAudio: true);
      await camera.initialize();
      if (!mounted) return camera.dispose();
      setState(() => _camera = camera);
    } catch (_) {
      if (mounted) setState(() => _error = 'Autorise la caméra et le micro, puis rouvre le Duo.');
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _camera?.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      await _camera!.startVideoRecording();
      await _player.setPlaylistMode(PlaylistMode.loop);
      await _player.seek(Duration.zero);
      await _player.play();
      setState(() {
        _recording = true;
        _seconds = 0;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        setState(() => _seconds++);
        if (_seconds >= 60) _stop();
      });
    } catch (_) {
      setState(() => _error = 'L’enregistrement n’a pas démarré.');
    }
  }

  Future<void> _stop() async {
    if (!_recording) return;
    _timer?.cancel();
    setState(() {
      _recording = false;
      _sending = true;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _player.pause();
      final file = await _camera!.stopVideoRecording();
      final request = http.MultipartRequest('POST', Uri.parse('${AuthService.baseUrl}/videos/${widget.videoId}/duo'))
        ..headers.addAll({'Accept': 'application/json', 'Authorization': 'Bearer ${SessionManager().authToken}'})
        ..fields['seconds'] = '${_seconds.clamp(1, 60)}'
        ..files.add(http.MultipartFile.fromBytes('video', await file.readAsBytes(), filename: 'duo.mp4'));
      final res = await http.Response.fromStream(await request.send().timeout(const Duration(minutes: 10)));
      if (res.statusCode != 201) throw res.statusCode;
      messenger.showSnackBar(const SnackBar(content: Text('Duo prêt : retrouve-le dans « Mes brouillons » sur ton profil.')));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Le duo n’a pas pu être créé ($e).')));
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: const Text('Duo')),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: Row(children: [
              Expanded(child: Video(controller: _controller, fit: BoxFit.cover, controls: NoVideoControls)),
              const SizedBox(width: 2),
              Expanded(
                child: camera == null
                    ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)))
                    : Center(child: CameraPreview(camera)),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: _sending
                ? const Column(children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 8),
                    Text('Création du duo… garde cet écran ouvert.', style: TextStyle(color: Colors.white70)),
                  ])
                : Column(children: [
                    Text(_recording ? '● $_seconds s' : 'Mets des écouteurs pour éviter l’écho.', style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: camera == null ? null : (_recording ? _stop : _start),
                      style: FilledButton.styleFrom(backgroundColor: Colors.red),
                      icon: Icon(_recording ? Icons.stop_rounded : Icons.fiber_manual_record),
                      label: Text(_recording ? 'Terminer' : 'Filmer mon duo'),
                    ),
                  ]),
          ),
        ]),
      ),
    );
  }
}
