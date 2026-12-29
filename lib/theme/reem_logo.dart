import 'package:flutter/material.dart';

import 'reem_theme.dart';

/// Logo Reem de la maquette : le « R » officiel, le nom et le slogan.
class ReemLogo extends StatelessWidget {
  const ReemLogo({super.key, this.size = 64, this.color});

  final double size;

  /// Couleur du texte (blanc sur fond violet) ; sinon celle du thème.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final text = color ?? context.reem.text;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/images/reem_logo.png',
          width: size * 1.3,
          height: size * 1.3,
          errorBuilder: (_, __, ___) => Icon(Icons.play_circle_fill, color: ReemColors.accent, size: size),
        ),
        Text(
          'Reem',
          style: TextStyle(color: text, fontSize: size * 0.6, fontWeight: FontWeight.w900),
        ),
        Text(
          'Connecte • Partage • Inspire',
          style: TextStyle(color: text, fontSize: 13, fontStyle: FontStyle.italic),
        ),
      ],
    );
  }
}
