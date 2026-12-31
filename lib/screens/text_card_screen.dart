import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../models/picked_sound.dart';
import '../theme/reem_theme.dart';
import '../widgets/music_library_sheet.dart';

class TextCardResult {
  TextCardResult(this.bytes, this.sound, {this.durationMs = 10000});
  final Uint8List bytes;
  final PickedSound? sound;

  /// Durée de la carte dans la vidéo (millisecondes)
  final int durationMs;
}

/// Publier un texte : on écrit sur un fond de couleur, on peut ajouter un son, puis « Suivant ».
class TextCardScreen extends StatefulWidget {
  const TextCardScreen({super.key, this.initialSound});
  final PickedSound? initialSound;

  @override
  State<TextCardScreen> createState() => _TextCardScreenState();
}

class _TextCardScreenState extends State<TextCardScreen> {
  static const _backgrounds = <List<Color>>[
    [Color(0xFF8F55FF), Color(0xFFFF8A2B)],
    [Color(0xFF141E30), Color(0xFF243B55)],
    [Color(0xFFFF512F), Color(0xFFDD2476)],
    [Color(0xFF11998E), Color(0xFF38EF7D)],
    [Color(0xFF396AFB), Color(0xFF6DD5FA)],
    [Color(0xFFF7971E), Color(0xFFFFD200)],
    [Color(0xFF000000), Color(0xFF1B1B1B)],
    [Color(0xFF0F2027), Color(0xFF2C5364)],
    [Color(0xFF7F00FF), Color(0xFFE100FF)],
    [Color(0xFFFF416C), Color(0xFFFF4B2B)],
    [Color(0xFF1D976C), Color(0xFF93F9B9)],
    [Color(0xFF2193B0), Color(0xFF6DD5ED)],
    [Color(0xFFEE9CA7), Color(0xFFFFDDE1)],
    [Color(0xFF42275A), Color(0xFF734B6D)],
    [Color(0xFF000428), Color(0xFF004E92)],
    [Color(0xFFC31432), Color(0xFF240B36)],
    [Color(0xFFF12711), Color(0xFFF5AF19)],
    [Color(0xFF134E5E), Color(0xFF71B280)],
    [Color(0xFF833AB4), Color(0xFFFD1D1D)],
    [Color(0xFFFF9966), Color(0xFFFF5E62)],
    [Color(0xFF3A1C71), Color(0xFFD76D77)],
    [Color(0xFF232526), Color(0xFF414345)],
    [Color(0xFF00B4DB), Color(0xFF0083B0)],
    [Color(0xFF8E2DE2), Color(0xFF4A00E0)],
    [Color(0xFFDA4453), Color(0xFF89216B)],
    [Color(0xFF603813), Color(0xFFB29F94)],
    [Color(0xFFFDFC47), Color(0xFF24FE41)],
  ];

  final _controller = TextEditingController();
  final _boundaryKey = GlobalKey();
  final _focus = FocusNode();
  int _bg = 0;
  double _hue1 = 265, _hue2 = 25, _light = 0.5; // couleur personnalisée
  List<Color>? _custom;
  Uint8List? _bgImage; // photo choisie comme fond

  Future<void> _pickImage() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    final bytes = r == null || r.files.isEmpty ? null : r.files.first.bytes;
    if (bytes != null && mounted) setState(() => _bgImage = bytes);
  }

  Future<void> _pickColors() async {
    _focus.unfocus();
    await showDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (context, setSheet) {
          Widget line(String label, double value, double max, ValueChanged<double> set) => Row(
                children: [
                  SizedBox(width: 90, child: Text(label, style: const TextStyle(color: Colors.white70))),
                  Expanded(
                    child: Slider(
                      value: value,
                      max: max,
                      onChanged: (v) {
                        set(v);
                        setState(() {
                          _bgImage = null;
                          _custom = [
                            HSLColor.fromAHSL(1, _hue1, 0.8, _light).toColor(),
                            HSLColor.fromAHSL(1, _hue2, 0.85, _light).toColor(),
                          ];
                        });
                        setSheet(() {});
                      },
                    ),
                  ),
                ],
              );
          return Dialog(
            alignment: Alignment.topCenter,
            insetPadding: const EdgeInsets.fromLTRB(12, 130, 12, 12),
            backgroundColor: const Color(0xEE141022),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  line('Couleur 1', _hue1, 360, (v) => _hue1 = v),
                  line('Couleur 2', _hue2, 360, (v) => _hue2 = v),
                  line('Luminosité', _light, 0.8, (v) => _light = v),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _tool(IconData icon, String tip, VoidCallback onTap) => IconButton.filled(
        tooltip: tip,
        onPressed: onTap,
        style: IconButton.styleFrom(backgroundColor: Colors.white12),
        icon: Icon(icon, color: Colors.white, size: 20),
      );
  bool _capturing = false;
  PickedSound? _sound;
  int _durationMs = 10000;
  static const _durations = <int>[5, 10, 15, 30, 60];

  @override
  void initState() {
    super.initState();
    _sound = widget.initialSound;
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  double get _fontSize {
    final n = _controller.text.length;
    if (n < 40) return 34;
    if (n < 100) return 28;
    if (n < 200) return 22;
    return 18;
  }

  Future<void> _pickSound() async {
    _focus.unfocus();
    final s = await showMusicLibrary(context);
    if (s != null && mounted) setState(() => _sound = s);
  }

  Future<void> _next() async {
    if (_controller.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Écris ton texte d\'abord')));
      return;
    }
    _focus.unfocus();
    setState(() => _capturing = true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    try {
      final boundary = _boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final ratio = 1080 / boundary.size.width;
      final image = await boundary.toImage(pixelRatio: ratio);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (!mounted) return;
      if (data == null) throw 'image vide';
      Navigator.of(context).pop(TextCardResult(data.buffer.asUint8List(), _sound, durationMs: _durationMs));
    } catch (e) {
      if (mounted) {
        setState(() => _capturing = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Impossible de créer l\'image : $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: Colors.white, fontSize: _fontSize, fontWeight: FontWeight.w800, height: 1.25);
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  IconButton(icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28), onPressed: () => Navigator.pop(context)),
                  Expanded(
                    child: Center(
                      child: GestureDetector(
                        onTap: _pickSound,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(20)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.music_note_rounded, color: Colors.white, size: 18),
                            const SizedBox(width: 6),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 170),
                              child: Text(_sound?.title ?? 'Ajouter un son', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                            ),
                            if (_sound != null) ...[
                              const SizedBox(width: 6),
                              GestureDetector(onTap: () => setState(() => _sound = null), child: const Icon(Icons.close_rounded, color: Colors.white70, size: 16)),
                            ],
                          ]),
                        ),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _next,
                    style: TextButton.styleFrom(backgroundColor: ReemColors.like, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                    child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('Suivant', style: TextStyle(fontWeight: FontWeight.w700))),
                  ),
                ],
              ),
            ),
            // Durée de la carte dans la vidéo
            SizedBox(
              height: 42,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.timer_rounded, color: Colors.white70, size: 18),
                  const SizedBox(width: 8),
                  for (final sec in _durations)
                    GestureDetector(
                      onTap: () => setState(() => _durationMs = sec * 1000),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          gradient: _durationMs == sec * 1000 ? ReemColors.gradient : null,
                          color: _durationMs == sec * 1000 ? null : Colors.white12,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Text('$sec s', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(
              height: 56,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                itemCount: _backgrounds.length + 2,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (_, n) {
                  if (n == 0) return _tool(Icons.palette_rounded, 'Ma couleur', _pickColors);
                  if (n == 1) return _tool(Icons.image_rounded, 'Ma photo', _pickImage);
                  final i = n - 2;
                  return GestureDetector(
                  onTap: () => setState(() {
                    _bg = i;
                    _custom = null;
                    _bgImage = null;
                  }),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: _backgrounds[i]),
                      border: Border.all(color: i == _bg ? Colors.white : Colors.white24, width: i == _bg ? 3 : 1),
                    ),
                  ),
                  );
                },
              ),
            ),
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(_capturing ? 0 : 14),
                    child: RepaintBoundary(
                      key: _boundaryKey,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _custom ?? _backgrounds[_bg]),
                          image: _bgImage == null
                              ? null
                              : DecorationImage(
                                  image: MemoryImage(_bgImage!),
                                  fit: BoxFit.cover,
                                  // léger voile pour que le texte reste lisible
                                  colorFilter: const ColorFilter.mode(Colors.black26, BlendMode.darken),
                                ),
                        ),
                        padding: const EdgeInsets.all(26),
                        alignment: Alignment.center,
                        child: _capturing
                            ? Text(_controller.text.trim(), textAlign: TextAlign.center, style: style)
                            : TextField(
                                controller: _controller,
                                focusNode: _focus,
                                autofocus: true,
                                maxLines: null,
                                maxLength: 400,
                                textAlign: TextAlign.center,
                                cursorColor: Colors.white,
                                style: style,
                                // Aucun cadre : on écrit librement sur le fond
                                decoration: const InputDecoration(
                                  filled: false,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  contentPadding: EdgeInsets.zero,
                                  counterText: '',
                                  hintText: 'Écris ici…',
                                  hintStyle: TextStyle(color: Colors.white54, fontSize: 30, fontWeight: FontWeight.w700),
                                ),
                              ),
                      ),
                    ),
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
