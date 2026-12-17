import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:google_sign_in/google_sign_in.dart';

/// Connexion / inscription avec Google.
///
/// IMPORTANT : colle ici ton « ID client » de type APPLICATION WEB (Google Cloud Console >
/// API et services > Identifiants), qui ressemble à 1234567890-abcdef.apps.googleusercontent.com.
/// Tu peux aussi le donner au build : flutter build web --release --dart-define=GOOGLE_CLIENT_ID=ton_id
/// Le même ID doit être mis dans GOOGLE_CLIENT_ID sur Render (backend).
class GoogleSignInService {
  static const String webClientId = String.fromEnvironment(
    'GOOGLE_CLIENT_ID',
    defaultValue: '28531208566-n0ausg06c8ij4vquj7l54gosn4jrj3fh.apps.googleusercontent.com',
  );

  static bool get isConfigured => !webClientId.startsWith('YOUR_');

  static bool get isSupportedPlatform =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  // Web : clientId = ID client web.  Android / iOS : serverClientId = ID client web (le jeton est alors
  // adressé à ton serveur). Sur iOS, l'ID client iOS vient du fichier Info.plist (GIDClientID).
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: ['email', 'profile'],
    clientId: kIsWeb ? webClientId : null,
    serverClientId: kIsWeb ? null : webClientId,
  );

  /// Renvoie le jeton à envoyer au serveur :
  ///  - le jeton d'identité (idToken) quand Google le fournit ;
  ///  - sinon « access:<jeton d'accès> » (cas fréquent sur le web), que le serveur vérifie lui aussi.
  Future<String?> signInAndGetIdToken() async {
    if (!isSupportedPlatform) {
      throw UnsupportedError('Google Sign-In n’est pas supporté sur cette plateforme. Utilisez un appareil Android, iOS ou Web.');
    }
    if (!isConfigured) {
      throw 'Connexion Google non configurée : l’ID client Google manque dans l’application.';
    }

    // Pas d'« await » avant signIn() : sur iPhone/Safari la fenêtre Google doit s'ouvrir directement après le clic,
    // sinon le navigateur la bloque et la connexion paraît « annulée ».
    GoogleSignInAccount? account;
    try {
      account = await _googleSignIn.signIn();
    } on PlatformException catch (e) {
      final details = (e.message ?? '').toLowerCase();
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          e.code == 'sign_in_failed' &&
          (details.contains('10') || details.contains('developer_error'))) {
        throw 'Google refuse cette application Android (DEVELOPER_ERROR). '
            'Vérifie dans Google Cloud Console le client OAuth Android avec '
            'le package com.example.reem_front et le SHA-1 de la signature '
            'utilisée pour cette version.';
      }
      throw 'Google [${e.code}] ${e.message ?? ''}'.trim();
    }
    if (account == null) {
      // Le message est volontairement différent de l'ancien pour savoir quelle version du site tu utilises.
      throw 'La fenêtre Google a été fermée ou bloquée (v3). Autorise les pop-ups pour ce site, puis réessaie.';
    }

    final auth = await account.authentication;
    final id = auth.idToken;
    if (id != null && id.isNotEmpty) return id;
    final access = auth.accessToken;
    if (access != null && access.isNotEmpty) return 'access:$access';
    throw 'Google n’a renvoyé aucun jeton de connexion. Réessaie, ou vérifie l’ID client Google et l’adresse du site autorisée.';
  }

  Future<void> signOut() async {
    await _googleSignIn.signOut();
  }
}
