/// Version légère d'une vidéo Cloudinary pour la lecture : 720 px de large, H.264, qualité adaptée.
/// Le fichier est souvent 3 à 10 fois plus petit que l'original : il démarre beaucoup plus vite.
/// L'adresse d'origine reste inchangée dans la base (téléchargement, partage…).
///
/// La chaîne doit rester identique à celle générée à l'envoi côté serveur (« eager »),
/// pour que Cloudinary serve une version déjà prête.
const String kReemVideoTransform = 'c_limit,f_mp4,q_auto:eco,vc_h264,w_720';

/// Interrupteur : false = on lit toujours la vidéo d'origine (utile si Cloudinary refuse les transformations).
const bool kUseOptimizedVideos = false;

String optimizedVideoUrl(String url) {
  if (!kUseOptimizedVideos) return url;
  const marker = '/video/upload/';
  final i = url.indexOf(marker);
  if (i < 0) return url;
  if (url.contains(kReemVideoTransform)) return url;
  final head = url.substring(0, i + marker.length);
  final tail = url.substring(i + marker.length);
  return '$head$kReemVideoTransform/$tail';
}
