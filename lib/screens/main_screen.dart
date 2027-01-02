import 'package:flutter/material.dart';

import 'splash_screen.dart';

void main() => runApp(const ReemApp());

/// Racine de l'application : titre, thème et premier écran.
class ReemApp extends StatelessWidget {
  const ReemApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'REEM',
      // Material 3 est déjà actif par défaut dans Flutter.
      theme: ThemeData(),
      home: const SplashScreen(),
    );
  }
}
