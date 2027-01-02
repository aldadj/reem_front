import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/reem_filters.dart';

/// Petite scène illustrée (ciel, soleil, colline, personnage, emoji) à laquelle on applique le filtre,
/// pour voir tout de suite l'effet sur un visage, un paysage et des couleurs.
class FilterThumb extends StatelessWidget {
  const FilterThumb({super.key, required this.filter, required this.index, this.size = 46, this.circle = false});
  final ReemFilter filter;
  final int index;
  final double size;
  final bool circle;

  /// Photo prise par la caméra à son ouverture : chaque cercle montre TOI avec le filtre.
  static final sample = ValueNotifier<Uint8List?>(null);

  static const _people = ['👩🏾', '👨🏿', '🧑🏽', '👧🏾', '👦🏿', '🧔🏾'];
  static const _accents = ['🌸', '⭐', '🌴', '🎈', '🦋', '🌈'];

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Uint8List?>(
        valueListenable: sample,
        builder: (context, photo, _) {
          if (photo == null) return _drawing(context);
          final image = ColorFiltered(
            colorFilter: filter.colorFilter,
            child: Image.memory(photo, width: size, height: size, fit: BoxFit.cover, cacheWidth: 160, gaplessPlayback: true),
          );
          return circle ? ClipOval(child: image) : ClipRRect(borderRadius: BorderRadius.circular(8), child: image);
        },
      );

  Widget _drawing(BuildContext context) {
    final person = _people[index % _people.length];
    final accent = _accents[(index ~/ 2) % _accents.length];
    Widget scene = SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF6EC1FF), Color(0xFFFFE3B0)],
              ),
            ),
          ),
          Positioned(
            right: size * 0.12,
            top: size * 0.08,
            child: Container(
              width: size * 0.22,
              height: size * 0.22,
              decoration: const BoxDecoration(color: Color(0xFFFFD23F), shape: BoxShape.circle),
            ),
          ),
          Positioned(
            left: -size * 0.2,
            right: -size * 0.2,
            bottom: -size * 0.35,
            height: size * 0.7,
            child: const DecoratedBox(
              decoration: BoxDecoration(color: Color(0xFF3DAA5C), borderRadius: BorderRadius.all(Radius.elliptical(200, 90))),
            ),
          ),
          Align(
            alignment: const Alignment(0, 0.35),
            child: Text(person, style: TextStyle(fontSize: size * 0.5, height: 1)),
          ),
          Positioned(
            left: size * 0.08,
            top: size * 0.1,
            child: Text(accent, style: TextStyle(fontSize: size * 0.22, height: 1)),
          ),
        ],
      ),
    );
    scene = ColorFiltered(colorFilter: filter.colorFilter, child: scene);
    return circle ? ClipOval(child: scene) : ClipRRect(borderRadius: BorderRadius.circular(8), child: scene);
  }
}
