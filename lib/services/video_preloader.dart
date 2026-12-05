// Préchargement des prochaines vidéos : sur mobile / ordinateur elles sont téléchargées
// en arrière-plan dans un dossier temporaire ; sur le web on ne fait rien de plus
// (le navigateur gère son propre cache).
export 'video_preloader_stub.dart' if (dart.library.io) 'video_preloader_io.dart';
