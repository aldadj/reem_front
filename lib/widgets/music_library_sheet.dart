import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../services/music_service.dart';
import '../theme/reem_theme.dart';

/// Son choisi : octets du fichier mp3 + nom à afficher.
class PickedSound {
  const PickedSound({required this.bytes, required this.fileName, required this.title});

  final Uint8List bytes;
  final String fileName;
  final String title;
}

/// Ouvre la bibliothèque de sons REEM (populaires + recherche). Renvoie le son choisi, ou null.
Future<PickedSound?> showMusicLibrary(BuildContext context) {
  return showModalBottomSheet<PickedSound>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _MusicLibrarySheet(),
  );
}

class _MusicLibrarySheet extends StatefulWidget {
  const _MusicLibrarySheet();

  @override
  State<_MusicLibrarySheet> createState() => _MusicLibrarySheetState();
}

class _MusicLibrarySheetState extends State<_MusicLibrarySheet> {
  final MusicService _service = MusicService();
  final TextEditingController _search = TextEditingController();
  final Player _preview = Player();
  Timer? _debounce;

  List<MusicTrack> _tracks = const [];
  bool _loading = true;
  String? _error;
  int? _previewId; // son en cours d'écoute
  bool _previewPlaying = false;
  int? _busyId; // son en cours de téléchargement
  String _lastQuery = '';

  StreamSubscription<bool>? _playingSub;

  @override
  void initState() {
    super.initState();
    _playingSub = _preview.stream.playing.listen((v) {
      if (mounted) setState(() => _previewPlaying = v);
    });
    _load('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _playingSub?.cancel();
    _preview.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load(String query) async {
    setState(() {
      _loading = true;
      _error = null;
      _lastQuery = query;
    });
    try {
      final tracks = await _service.search(query);
      if (!mounted || query != _lastQuery) return;
      setState(() {
        _tracks = tracks;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || query != _lastQuery) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () => _load(value.trim()));
  }

  Future<void> _togglePreview(MusicTrack track) async {
    if (_previewId == track.id && _previewPlaying) {
      await _preview.pause();
      return;
    }
    setState(() => _previewId = track.id);
    try {
      await _preview.open(Media(track.audioUrl));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Impossible d'écouter ce son.")));
      }
    }
  }

  Future<void> _use(MusicTrack track) async {
    if (_busyId != null) return;
    await _preview.pause();
    setState(() => _busyId = track.id);
    try {
      final bytes = await _service.download(track);
      if (!mounted) return;
      Navigator.of(context).pop(PickedSound(bytes: bytes, fileName: 'reem_son_${track.id}.mp3', title: '${track.title} · ${track.artist}'));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyId = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _importFromDevice() async {
    await _preview.pause();
    final result = await FilePicker.platform.pickFiles(type: FileType.audio, withData: true);
    if (!mounted || result == null) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Impossible de lire ce fichier audio.')));
      return;
    }
    Navigator.of(context).pop(PickedSound(bytes: bytes, fileName: file.name, title: file.name));
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.82;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        height: height,
        decoration: const BoxDecoration(
          color: ReemColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 42, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4))),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Sons', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                  ),
                  TextButton.icon(
                    onPressed: _importFromDevice,
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('Mon appareil'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                controller: _search,
                onChanged: _onSearchChanged,
                textInputAction: TextInputAction.search,
                onSubmitted: (v) => _load(v.trim()),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Rechercher un son, un artiste…',
                  hintStyle: const TextStyle(color: ReemColors.textMuted),
                  prefixIcon: const Icon(Icons.search_rounded, color: ReemColors.textMuted),
                  filled: true,
                  fillColor: ReemColors.surfaceHigh,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _lastQuery.isEmpty ? 'Populaires cette semaine' : 'Résultats pour « $_lastQuery »',
                  style: const TextStyle(color: ReemColors.textMuted, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator(color: ReemColors.primary));
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, color: Colors.white38, size: 40),
              const SizedBox(height: 10),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: () => _load(_lastQuery), child: const Text('Réessayer')),
            ],
          ),
        ),
      );
    }
    if (_tracks.isEmpty) {
      return const Center(child: Text('Aucun son trouvé.', style: TextStyle(color: Colors.white70)));
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
      itemCount: _tracks.length,
      itemBuilder: (context, i) => _row(_tracks[i]),
    );
  }

  Widget _row(MusicTrack track) {
    final playing = _previewId == track.id && _previewPlaying;
    final busy = _busyId == track.id;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      leading: GestureDetector(
        onTap: () => _togglePreview(track),
        child: Stack(
          alignment: Alignment.center,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 52,
                height: 52,
                child: track.cover.isEmpty
                    ? Container(color: ReemColors.surfaceHigh, child: const Icon(Icons.music_note_rounded, color: Colors.white38))
                    : Image.network(
                        track.cover,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(color: ReemColors.surfaceHigh),
                      ),
              ),
            ),
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(12)),
              child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 28),
            ),
          ],
        ),
      ),
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      subtitle: Text(
        '${track.artist} · ${track.durationLabel}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: ReemColors.textMuted, fontSize: 12.5),
      ),
      trailing: GestureDetector(
        onTap: busy ? null : () => _use(track),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(18)),
          child: busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Utiliser', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
        ),
      ),
    );
  }
}
