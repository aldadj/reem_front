import '../widgets/music_library_sheet.dart';

/// Son en attente : choisi depuis une vidéo du fil (« utiliser ce son »).
/// L'éditeur le prend au moment où l'utilisateur arrive dessus, puis il est vidé.
class PendingSound {
  PendingSound._();

  static PickedSound? _sound;
  static DateTime? _at;

  /// Filtre choisi en direct dans la caméra (index dans ReemFilters.all) ; l'éditeur le reprend.
  static int? filterIndex;

  /// Cadrage choisi dans la caméra pour une image large (webcam) : true = remplir le cadre 9:16, false = image entière
  static bool? cropFill;

  static bool? takeCropFill() {
    final v = cropFill;
    cropFill = null;
    return v;
  }

  static PickedSound? peek() => _sound;

  static int? takeFilter() {
    final f = filterIndex;
    filterIndex = null;
    return f;
  }

  static void set(PickedSound sound) {
    _sound = sound;
    _at = DateTime.now();
  }

  static PickedSound? take() {
    final sound = _sound;
    final at = _at;
    _sound = null;
    _at = null;
    if (sound == null || at == null) return null;
    if (DateTime.now().difference(at) > const Duration(minutes: 30)) return null;
    return sound;
  }

  static void clear() {
    _sound = null;
    _at = null;
    filterIndex = null;
    cropFill = null;
  }
}
