// Préchargement des prochaines vidéos :
//  - téléphone / ordinateur : téléchargées en arrière-plan dans un dossier temporaire ;
//  - web : le navigateur les charge d'avance (éléments vidéo cachés) et les garde en cache.
export 'video_preloader_stub.dart'
    if (dart.library.io) 'video_preloader_io.dart'
    if (dart.library.js_interop) 'video_preloader_web.dart';
