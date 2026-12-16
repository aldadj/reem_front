import 'dart:typed_data';

/// Son choisi pour une vidéo : le fichier audio + (si c'est un morceau REEM MUSIC) ses informations.
/// Les champs « musique » sont facultatifs : un fichier importé depuis l'appareil n'en a pas.
class PickedSound {
  const PickedSound({
    required this.bytes,
    required this.fileName,
    required this.title,
    this.sourceUrl,
    this.trackId,
    this.artistName = '',
    this.coverUrl = '',
    this.startMs = 0,
    this.endMs = 0,
    this.musicVolume = 1.0,
    this.originalVolume = 0.0,
    this.durationMs = 0,
    this.waveform,
  });

  final Uint8List bytes;
  final String fileName;
  final String title;

  /// Source lue immédiatement en caméra pendant le téléchargement des octets.
  final String? sourceUrl;

  /// Identifiant du morceau REEM MUSIC (null = fichier de l'appareil)
  final int? trackId;
  final String artistName;
  final String coverUrl;

  /// Passage choisi dans le morceau (millisecondes) ; endMs = 0 : jusqu'à la fin
  final int startMs;
  final int endMs;
  final double musicVolume;
  final double originalVolume;

  /// Durée de toute la chanson et sa forme d'onde (pour la piste musicale de l'éditeur)
  final int durationMs;
  final List<double>? waveform;

  bool get isLibraryTrack => trackId != null;
}
