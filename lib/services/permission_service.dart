import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

/// Demande d'un seul coup, au lancement de l'application, tout ce qu'il faut pour créer
/// des vidéos : caméra, micro, photos / vidéos et stockage.
/// Ensuite, l'écran de la caméra s'ouvre directement, sans nouvelle fenêtre d'autorisation.
///
/// Sur le web, c'est le navigateur qui gère l'autorisation (une seule fois par site) : rien à faire ici.
class PermissionService {
  PermissionService._();

  static bool _asked = false;

  static Future<void> requestAllOnce() async {
    if (kIsWeb || _asked) return;
    _asked = true;
    try {
      await <Permission>[
        Permission.camera,
        Permission.microphone,
        Permission.photos,
        Permission.videos,
        Permission.storage,
        Permission.notification,
      ].request();
    } catch (e) {
      debugPrint('Permissions : $e');
    }
  }

  /// true si la caméra et le micro sont accordés.
  static Future<bool> cameraReady() async {
    if (kIsWeb) return true;
    return await Permission.camera.isGranted && await Permission.microphone.isGranted;
  }

  /// Si l'utilisateur a refusé définitivement, on ouvre les réglages de l'application.
  static Future<void> openSettings() => openAppSettings();
}
