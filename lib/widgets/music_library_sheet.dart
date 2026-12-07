import 'package:flutter/material.dart';

import '../models/picked_sound.dart';
import '../screens/reem_music_screen.dart';

// Les anciens fichiers importent PickedSound depuis ici : on le garde accessible.
export '../models/picked_sound.dart';

/// Ouvre REEM MUSIC (recherche, catégories, aperçu, découpage). Renvoie le son choisi, ou null.
Future<PickedSound?> showMusicLibrary(BuildContext context) {
  return Navigator.of(context).push<PickedSound>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ReemMusicScreen()),
  );
}
