import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/reem_theme.dart';

/// Hauteur de la barre (sans la zone de sécurité du téléphone).
const double kReemNavHeight = 92;
const double kReemNavBottomGap = 0;
/// Surélévation de la barre par rapport au bas de l’écran.
const double kReemNavLift = 0;

/// Hauteur totale de la barre posée en bas. L'écran qui la contient la place sous son contenu
/// (Column), donc le contenu s'arrête où la barre commence : plus rien de visible derrière.
double reemNavInset(BuildContext context) {
  return kReemNavHeight + kReemNavBottomGap + MediaQuery.paddingOf(context).bottom;
}

/// Permet de cacher la barre (par exemple quand les commentaires d'une vidéo sont ouverts).
class ReemNavController {
  ReemNavController._();

  static final ValueNotifier<bool> hidden = ValueNotifier<bool>(false);
}

class ReemNavBar extends StatelessWidget {
  const ReemNavBar({super.key, required this.currentIndex, required this.onTap, this.messagesBadge = 0});

  final int currentIndex;
  final ValueChanged<int> onTap;
  final int messagesBadge;

  static const Color _ink = Color(0xFF3B1878);
  static const Color _violet = Color(0xFF6A14E0);

  Widget _item(int index, IconData icon, String label, {int badge = 0, required bool dark}) {
    // « Ami(e)s » (1) s'ouvre depuis l'en-tête : on garde alors Accueil allumé
    final selected = index == 0 ? currentIndex <= 1 : index != 1 && currentIndex == index;
    final color = dark ? (selected ? Colors.white : const Color(0xFF9D96B3)) : (selected ? _violet : _ink);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap(index);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          margin: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: selected ? (dark ? const Color(0xFF2B1D50) : const Color(0xFFE6D8FC)) : Colors.transparent,
            borderRadius: BorderRadius.circular(30),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: badge > 0,
                label: Text(badge > 99 ? '99+' : '$badge'),
                child: Icon(icon, color: color, size: 25),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, style: TextStyle(color: color, fontSize: 11.5, fontWeight: selected ? FontWeight.w800 : FontWeight.w600)),
              ),
              const SizedBox(height: 2),
              Container(
                width: 30,
                height: 3,
                decoration: BoxDecoration(
                  color: selected ? ReemColors.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    final width = math.min(MediaQuery.sizeOf(context).width, 560.0);
    final dark = context.isDarkMode;

    final bar = SizedBox(
      width: width,
      height: kReemNavHeight,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          // Liseré violet → orange sous la barre blanche
          Positioned(
            left: 8,
            right: 8,
            top: 20,
            bottom: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF3A0CA3), Color(0xFF7B2CF0), ReemColors.accent]),
                borderRadius: BorderRadius.circular(36),
                boxShadow: const [BoxShadow(color: Color(0x553A0CA3), blurRadius: 16, offset: Offset(0, 6))],
              ),
            ),
          ),
          Positioned(
            left: 8,
            right: 8,
            top: 14,
            bottom: 11,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: dark ? const Color(0xF2141022) : const Color(0xFFFCFAFF),
                borderRadius: BorderRadius.circular(34),
              ),
              child: Row(
                children: [
                  _item(0, Icons.home_rounded, 'Accueil', dark: dark),
                  _item(1, Icons.explore_rounded, 'Découvrir', dark: dark),
                  const SizedBox(width: 76),
                  _item(3, Icons.notifications_rounded, 'Notifications', badge: messagesBadge, dark: dark),
                  _item(4, Icons.person_rounded, 'Profil', dark: dark),
                ],
              ),
            ),
          ),
          Positioned(top: 0, child: _PublishButton(onTap: () => onTap(2))),
        ],
      ),
    );

    return ValueListenableBuilder<bool>(
      valueListenable: ReemNavController.hidden,
      builder: (context, hidden, child) => IgnorePointer(
        ignoring: hidden,
        // ClipRect : la barre repliée ne doit pas rester dessinée en bas de l'écran
        child: ClipRect(
          child: AnimatedAlign(
            alignment: Alignment.bottomCenter,
            heightFactor: hidden ? 0 : 1,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            child: child,
          ),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomSafe),
        child: Center(heightFactor: 1, child: bar),
      ),
    );
  }
}

/// Bouton central : caméra dans un disque dégradé, avec ses ondes.
class _PublishButton extends StatelessWidget {
  const _PublishButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Publier une vidéo',
      child: GestureDetector(
        onTap: () {
          HapticFeedback.mediumImpact();
          onTap();
        },
        child: CustomPaint(
          painter: _WavesPainter(),
          child: Container(
            width: 62,
            height: 62,
            margin: const EdgeInsets.fromLTRB(7, 7, 7, 0),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: context.isDarkMode ? const Color(0xFF141022) : Colors.white, width: 3),
              gradient: const LinearGradient(
                begin: Alignment.bottomLeft,
                end: Alignment.topRight,
                colors: [Color(0xFF2E0A9E), Color(0xFF9B10E0), Color(0xFFFF4D0A), ReemColors.accent],
              ),
              boxShadow: const [BoxShadow(color: Color(0x667B2CF0), blurRadius: 12)],
            ),
            child: const Icon(Icons.videocam_rounded, color: Colors.white, size: 30),
          ),
        ),
      ),
    );
  }
}

class _WavesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, 7 + 31);
    final rect = Rect.fromCircle(center: center, radius: 36.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..shader = const LinearGradient(colors: [Color(0xFF3A0CA3), Color(0xFFD01BB0), ReemColors.accent]).createShader(rect);
    canvas.drawArc(rect, math.pi * 1.2, math.pi * 0.6, false, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
