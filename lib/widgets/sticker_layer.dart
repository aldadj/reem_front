import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Texte ou emoji posé sur la vidéo. Position en fraction du cadre 9:16.
class Sticker {
  Sticker(this.text, this.color);
  final String text;
  final Color color;
  Offset pos = const Offset(.5, .5);
  double scale = 1, angle = 0;

  TextStyle style(double width) => TextStyle(
        color: color,
        fontSize: width * .09 * scale,
        fontWeight: FontWeight.w800,
        shadows: const [Shadow(color: Colors.black87, blurRadius: 6)],
      );
}

/// Glisser pour déplacer, pincer pour agrandir et tourner, double appui pour supprimer.
class StickerLayer extends StatefulWidget {
  const StickerLayer({super.key, required this.items, required this.onChanged});
  final List<Sticker> items;
  final VoidCallback onChanged;
  @override
  State<StickerLayer> createState() => _StickerLayerState();
}

class _StickerLayerState extends State<StickerLayer> {
  double _scale = 1, _angle = 0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      return Stack(children: [
        for (final s in widget.items)
          Positioned(
            left: s.pos.dx * box.maxWidth,
            top: s.pos.dy * box.maxHeight,
            child: FractionalTranslation(
              translation: const Offset(-.5, -.5),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: () {
                  widget.items.remove(s);
                  widget.onChanged();
                },
                onScaleStart: (_) {
                  _scale = s.scale;
                  _angle = s.angle;
                },
                onScaleUpdate: (d) {
                  s.scale = (_scale * d.scale).clamp(.3, 6.0);
                  s.angle = _angle + d.rotation;
                  s.pos += Offset(d.focalPointDelta.dx / box.maxWidth, d.focalPointDelta.dy / box.maxHeight);
                  widget.onChanged();
                },
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Transform.rotate(angle: s.angle, child: Text(s.text, textAlign: TextAlign.center, style: s.style(box.maxWidth))),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

/// Image transparente 720 x 1280 incrustée dans la vidéo finale.
Future<Uint8List> renderStickers(List<Sticker> items) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  for (final s in items) {
    final painter = TextPainter(
      text: TextSpan(text: s.text, style: s.style(720)),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.save();
    canvas.translate(s.pos.dx * 720, s.pos.dy * 1280);
    canvas.rotate(s.angle);
    painter.paint(canvas, Offset(-painter.width / 2, -painter.height / 2));
    canvas.restore();
  }
  final image = await recorder.endRecording().toImage(720, 1280);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Future<Sticker?> pickSticker(BuildContext context) {
  final input = TextEditingController();
  var color = Colors.white;
  return showModalBottomSheet<Sticker>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(ctx).bottom + 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: input,
            decoration: const InputDecoration(hintText: 'Ton texte…'),
            onSubmitted: (t) => Navigator.pop(ctx, t.trim().isEmpty ? null : Sticker(t.trim(), color)),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, children: [
            for (final c in [Colors.white, Colors.black, Colors.yellow, Colors.orange, Colors.pink, Colors.purpleAccent, Colors.lightBlue, Colors.green])
              GestureDetector(
                onTap: () => set(() => color = c),
                child: CircleAvatar(radius: 14, backgroundColor: c, child: c == color ? const Icon(Icons.check, size: 16, color: Colors.grey) : null),
              ),
          ]),
          const SizedBox(height: 10),
          Wrap(children: [
            for (final e in '😀 😂 😍 😎 🥳 😭 😡 🤔 👍 👏 🙏 💪 🔥 ❤️ 💯 ✨ 🎉 🎵 ⭐ 👑 🇧🇫 🌍 📍 💸'.split(' '))
              IconButton(onPressed: () => Navigator.pop(ctx, Sticker(e, color)), icon: Text(e, style: const TextStyle(fontSize: 26))),
          ]),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, input.text.trim().isEmpty ? null : Sticker(input.text.trim(), color)),
            child: const Text('Ajouter le texte'),
          ),
        ]),
      ),
    ),
  );
}
