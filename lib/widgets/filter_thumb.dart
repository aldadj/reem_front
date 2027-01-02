import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/reem_filters.dart';

/// Miniature d'un filtre : la photo de la caméra si elle existe, sinon une petite scène illustrée
/// (ciel, soleil, colline, personnage, emoji), pour voir tout de suite l'effet sur un visage,
/// un paysage et des couleurs.
class FilterThumb extends StatelessWidget {
  const FilterThumb({super.key, required this.filter, required this.index, this.size = 46, this.circle = false});

  final ReemFilter filter;

  /// Position du filtre dans la liste : choisit le personnage et l'emoji de la scène.
  final int index;
  final double size;
  final bool circle;

  /// Photo prise par la caméra à son ouverture : chaque cercle montre TOI avec le filtre.
  static final sample = ValueNotifier<Uint8List?>(null);

  static const _minCacheWidth = 160;

  @override
  Widget build(BuildContext context) {
    final filtered = ColorFiltered(
      colorFilter: filter.colorFilter,
      child: SizedBox.square(
        dimension: size,
        child: ValueListenableBuilder<Uint8List?>(
          valueListenable: sample,
          builder: (context, photo, scene) => photo == null ? scene! : _photo(context, photo, scene!),
          child: _ThumbScene(index: index, size: size),
        ),
      ),
    );
    return circle ? ClipOval(child: filtered) : ClipRRect(borderRadius: BorderRadius.circular(8), child: filtered);
  }

  Widget _photo(BuildContext context, Uint8List photo, Widget fallback) {
    // Décodage à la taille réelle en pixels : net même pour une grande miniature.
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    return Image.memory(
      photo,
      fit: BoxFit.cover,
      cacheWidth: math.max(_minCacheWidth, pixels),
      gaplessPlayback: true,
      // Photo illisible : on garde la scène dessinée plutôt qu'une image cassée.
      errorBuilder: (context, error, stackTrace) => fallback,
    );
  }
}

/// Scène dessinée affichée tant qu'il n'y a pas de photo.
class _ThumbScene extends StatelessWidget {
  const _ThumbScene({required this.index, required this.size});

  final int index;
  final double size;

  static const _people = ['👩🏾', '👨🏿', '🧑🏽', '👧🏾', '👦🏿', '🧔🏾'];
  static const _accents = ['🌸', '⭐', '🌴', '🎈', '🦋', '🌈'];

  static const _skyTop = Color(0xFF6EC1FF);
  static const _skyBottom = Color(0xFFFFE3B0);
  static const _sun = Color(0xFFFFD23F);
  static const _hill = Color(0xFF3DAA5C);

  @override
  Widget build(BuildContext context) {
    final person = _people[index % _people.length];
    final accent = _accents[(index ~/ 2) % _accents.length];

    // Décor uniquement : le lecteur d'écran n'a pas à lire les emojis.
    return ExcludeSemantics(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [_skyTop, _skyBottom],
              ),
            ),
          ),
          Positioned(
            right: size * 0.12,
            top: size * 0.08,
            width: size * 0.22,
            height: size * 0.22,
            child: const DecoratedBox(
              decoration: BoxDecoration(color: _sun, shape: BoxShape.circle),
            ),
          ),
          Positioned(
            left: -size * 0.2,
            right: -size * 0.2,
            bottom: -size * 0.35,
            height: size * 0.7,
            child: const DecoratedBox(
              decoration: BoxDecoration(
                color: _hill,
                borderRadius: BorderRadius.all(Radius.elliptical(200, 90)),
              ),
            ),
          ),
          Align(
            alignment: const Alignment(0, 0.35),
            child: _emoji(person, size * 0.5),
          ),
          Positioned(
            left: size * 0.08,
            top: size * 0.1,
            child: _emoji(accent, size * 0.22),
          ),
        ],
      ),
    );
  }

  /// Sans mise à l'échelle : l'emoji suit [size], pas la taille de texte réglée sur le téléphone.
  static Widget _emoji(String emoji, double fontSize) => Text(
        emoji,
        textScaler: TextScaler.noScaling,
        style: TextStyle(fontSize: fontSize, height: 1),
      );
}
