import 'package:flutter/foundation.dart';

/// Réglages partagés par toutes les vidéos : son coupé et sous-titres affichés.
class ReemAudio {
  ReemAudio._();

  static final ValueNotifier<bool> muted = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> subtitles = ValueNotifier<bool>(false);
}
