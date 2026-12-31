import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Styles d'écriture et effets, comme dans les apps de stories.
const stickerFonts = ['Classic', 'Elegance', 'Neon', 'Retro', 'Comic'];
const _families = ['Montserrat', 'Cormorant Garamond', 'Oswald', 'Lobster', 'Comic Neue'];
const _colors = [Colors.white, Colors.black, Color(0xFFFF2E93), Colors.red, Colors.orange, Colors.yellow, Colors.green, Colors.lightBlue, Colors.blue, Colors.purpleAccent];
enum StickerEffect { shadow, box, neon, outline }

class Sticker {
  Sticker(this.text, {this.color = Colors.white, this.font = 0, this.effect = StickerEffect.shadow, this.align = TextAlign.center, this.scale = 1});
  String text;
  Color color;
  int font;
  StickerEffect effect;
  TextAlign align;
  double scale, angle = 0;
  Offset pos = const Offset(.5, .5); // fraction du cadre 9:16

  /// Couleur des lettres quand elles sont sur un fond plein.
  Color get ink => effect != StickerEffect.box ? color : (color.computeLuminance() > .6 ? Colors.black : Colors.white);

  TextStyle style(double width, {bool stroke = false}) {
    final size = width * .09 * scale;
    final glow = switch (effect) {
      StickerEffect.neon => [Shadow(color: color, blurRadius: size * .25), Shadow(color: color, blurRadius: size * .6)],
      StickerEffect.shadow => [Shadow(color: Colors.black87, blurRadius: size * .15)],
      _ => <Shadow>[],
    };
    final base = TextStyle(
      fontSize: size,
      fontWeight: FontWeight.w800,
      color: stroke ? null : (effect == StickerEffect.neon ? Colors.white : ink),
      shadows: stroke ? null : glow,
      foreground: stroke
          ? (Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = size * .16
            ..strokeJoin = StrokeJoin.round
            ..color = color.computeLuminance() > .5 ? Colors.black : Colors.white)
          : null,
    );
    return GoogleFonts.getFont(_families[font], textStyle: base);
  }

  TextPainter _painter(double width, {bool stroke = false}) => TextPainter(
        text: TextSpan(text: text, style: style(width, stroke: stroke)),
        textAlign: align,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: width * math.max(1, scale) * .92);

  Size size(double width) {
    final p = _painter(width);
    return Size(p.width + width * .04, p.height + width * .02);
  }

  /// Même dessin pour l'aperçu et pour la vidéo finale.
  void paint(Canvas canvas, double width) {
    final p = _painter(width);
    final at = Offset(width * .02, width * .01);
    if (effect == StickerEffect.box) {
      canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size(width), Radius.circular(width * .025)), Paint()..color = color);
    }
    if (effect == StickerEffect.outline) _painter(width, stroke: true).paint(canvas, at);
    p.paint(canvas, at);
  }
}

class _StickerPainter extends CustomPainter {
  _StickerPainter(this.sticker, this.width);
  final Sticker sticker;
  final double width;
  @override
  void paint(Canvas canvas, Size size) => sticker.paint(canvas, width);
  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

/// Glisser, pincer (agrandir, tourner), appuyer pour modifier, double appui pour supprimer.
class StickerLayer extends StatefulWidget {
  const StickerLayer({super.key, required this.items, required this.onChanged});
  final List<Sticker> items;
  final VoidCallback onChanged;
  @override
  State<StickerLayer> createState() => _StickerLayerState();
}

class _StickerLayerState extends State<StickerLayer> {
  double _scale = 1, _angle = 0;
  Sticker? _dragged;
  bool get _overTrash => _dragged != null && _dragged!.pos.dy > .82;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      return Stack(clipBehavior: Clip.none, children: [
        for (final s in widget.items)
          Positioned(
            left: s.pos.dx * w,
            top: s.pos.dy * box.maxHeight,
            child: FractionalTranslation(
              translation: const Offset(-.5, -.5),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  final edited = await pickText(context, s);
                  if (edited != null) {
                    if (edited.text.isEmpty) widget.items.remove(s);
                    widget.onChanged();
                  }
                },
                onDoubleTap: () {
                  widget.items.remove(s);
                  widget.onChanged();
                },
                onScaleStart: (_) {
                  setState(() => _dragged = s);
                  _scale = s.scale;
                  _angle = s.angle;
                },
                onScaleUpdate: (d) {
                  s.scale = (_scale * d.scale).clamp(.3, 6.0);
                  s.angle = _angle + d.rotation;
                  s.pos += Offset(d.focalPointDelta.dx / w, d.focalPointDelta.dy / box.maxHeight);
                  widget.onChanged();
                },
                onScaleEnd: (_) {
                  if (_overTrash) widget.items.remove(s);
                  setState(() => _dragged = null);
                  widget.onChanged();
                },
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Transform.rotate(angle: s.angle, child: CustomPaint(size: s.size(w), painter: _StickerPainter(s, w))),
                ),
              ),
            ),
          ),
        if (_dragged != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: box.maxHeight * .04,
            child: IgnorePointer(
              child: Center(
                child: CircleAvatar(
                  radius: _overTrash ? 34 : 26,
                  backgroundColor: _overTrash ? Colors.red : Colors.black54,
                  child: const Icon(Icons.delete_outline, color: Colors.white),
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
  for (final s in items) {
    s.style(720);
  }
  await GoogleFonts.pendingFonts();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  for (final s in items) {
    final size = s.size(720);
    canvas.save();
    canvas.translate(s.pos.dx * 720, s.pos.dy * 1280);
    canvas.rotate(s.angle);
    canvas.translate(-size.width / 2, -size.height / 2);
    s.paint(canvas, 720);
    canvas.restore();
  }
  final image = await recorder.endRecording().toImage(720, 1280);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// Saisie plein écran : style, couleur, alignement, effet et taille.
/// Avec [edit], modifie le texte existant.
Future<Sticker?> pickText(BuildContext context, [Sticker? edit]) {
  final s = edit == null
      ? Sticker('')
      : Sticker(edit.text, color: edit.color, font: edit.font, effect: edit.effect, align: edit.align, scale: edit.scale);
  final input = TextEditingController(text: s.text);
  return showDialog<Sticker>(
    context: context,
    barrierColor: Colors.black54,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      void done() {
        final text = input.text.trim();
        if (text.isEmpty) return Navigator.pop(ctx);
        final out = edit ?? s;
        out
          ..text = text
          ..color = s.color
          ..font = s.font
          ..effect = s.effect
          ..align = s.align
          ..scale = s.scale;
        Navigator.pop(ctx, out);
      }

      final width = math.min(MediaQuery.sizeOf(ctx).width, 430.0);
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              TextButton(
                // Vider puis fermer : le calque retire les textes vides
                onPressed: () {
                  edit?.text = '';
                  Navigator.pop(ctx, edit);
                },
                child: Text(edit == null ? 'Annuler' : 'Supprimer', style: const TextStyle(color: Colors.redAccent, fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              TextButton(onPressed: done, child: const Text('Terminé', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800))),
            ]),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (var i = 0; i < stickerFonts.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(stickerFonts[i], style: GoogleFonts.getFont(_families[i])),
                      selected: s.font == i,
                      onSelected: (_) => set(() => s.font = i),
                    ),
                  ),
              ]),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                IconButton(
                  tooltip: 'Alignement',
                  color: Colors.white,
                  icon: Icon(s.align == TextAlign.left ? Icons.format_align_left : s.align == TextAlign.right ? Icons.format_align_right : Icons.format_align_center),
                  onPressed: () => set(() => s.align = s.align == TextAlign.center ? TextAlign.left : s.align == TextAlign.left ? TextAlign.right : TextAlign.center),
                ),
                IconButton(
                  tooltip: 'Effet',
                  color: Colors.white,
                  icon: const Icon(Icons.auto_awesome),
                  onPressed: () => set(() => s.effect = StickerEffect.values[(s.effect.index + 1) % StickerEffect.values.length]),
                ),
                for (final c in _colors)
                  GestureDetector(
                    onTap: () => set(() => s.color = c),
                    child: Padding(
                      padding: const EdgeInsets.all(5),
                      child: CircleAvatar(radius: 13, backgroundColor: Colors.white, child: CircleAvatar(radius: s.color == c ? 8 : 12, backgroundColor: c)),
                    ),
                  ),
              ]),
            ),
            Expanded(
              child: Row(children: [
                RotatedBox(quarterTurns: 3, child: Slider(value: s.scale.clamp(.4, 3.0), min: .4, max: 3, onChanged: (v) => set(() => s.scale = v))),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: TextField(
                        controller: input,
                        autofocus: true,
                        maxLines: null,
                        textAlign: s.align,
                        style: s.style(width).copyWith(backgroundColor: s.effect == StickerEffect.box ? s.color : null),
                        decoration: const InputDecoration(filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 24),
              ]),
            ),
          ]),
        ),
      );
    }),
  );
}

/// Panneau de gros stickers (emojis et textes décorés).
Future<Sticker?> pickSticker(BuildContext context) {
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  const months = ['JANV', 'FÉVR', 'MARS', 'AVR', 'MAI', 'JUIN', 'JUIL', 'AOÛT', 'SEPT', 'OCT', 'NOV', 'DÉC'];
  final words = [
    Sticker('${two(now.hour)}:${two(now.minute)}', effect: StickerEffect.box, color: Colors.white, scale: 1.6),
    Sticker('${now.day}\n${months[now.month - 1]}', effect: StickerEffect.box, color: Colors.red, scale: 1.4),
    Sticker('HAPPY\nNEW YEAR', font: 3, effect: StickerEffect.neon, color: const Color(0xFFFF2E93), scale: 1.4),
    Sticker('2027\nIS CALLING', font: 2, effect: StickerEffect.outline, color: Colors.white, scale: 1.3),
    Sticker('Good Luck', font: 3, effect: StickerEffect.outline, color: Colors.yellow, scale: 1.4),
    Sticker('#Reem', effect: StickerEffect.box, color: Colors.orange, scale: 1.2),
    Sticker('@ami', effect: StickerEffect.box, color: Colors.purpleAccent, scale: 1.2),
    Sticker('LIVE', effect: StickerEffect.box, color: const Color(0xFFFF2E93), scale: 1.2),
  ];
  const emojis = '😍 🥰 😂 🤣 😎 🥳 😭 😡 🤯 😱 🤔 🙄 😴 🤩 🔥 ❤️ 💔 💯 ✨ 🎉 🎂 🎵 ⭐ 👑 👍 👏 🙏 💪 👀 🇧🇫 🌍 🌹 🌼 ⚽ 🚀 💸';
  return showModalBottomSheet<Sticker>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xF21B1826),
    builder: (ctx) => SizedBox(
      height: MediaQuery.sizeOf(ctx).height * .55,
      child: ListView(padding: const EdgeInsets.all(14), children: [
        Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
          for (final w in words)
            ActionChip(label: Text(w.text.replaceAll('\n', ' ')), onPressed: () => Navigator.pop(ctx, w)),
        ]),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final e in emojis.split(' '))
              InkWell(
                onTap: () => Navigator.pop(ctx, Sticker(e, scale: 3)),
                child: Center(child: Text(e, style: const TextStyle(fontSize: 46))),
              ),
          ],
        ),
      ]),
    ),
  );
}
