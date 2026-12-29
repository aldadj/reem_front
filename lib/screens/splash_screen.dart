import 'package:flutter/material.dart';

import 'feed_screen.dart';

/// L'app s'ouvre directement sur les vidéos, avec ou sans compte.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) => const FeedScreen();
}
