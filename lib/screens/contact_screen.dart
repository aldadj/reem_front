import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/reem_theme.dart';

/// Adresse utilisée quand l'assistant ne sait pas répondre (à adapter).
const String kSupportEmail = 'alisnybelem@gmail.com';

class _Intent {
  const _Intent(this.id, this.label, this.keywords, this.answer, [this.followUps = const []]);

  final String id;
  final String label;
  final List<String> keywords;
  final String answer;
  final List<String> followUps; // ids proposés ensuite
}

const List<_Intent> _intents = [
  _Intent(
    'login',
    'Connexion et compte',
    ['connexion', 'connecter', 'connecte', 'login', 'compte', 'inscription', 'inscrire', 'creer un compte', 'google', 'email', 'identifiant'],
    'Pour te connecter, utilise ton e-mail et ton mot de passe, ou le bouton Google. Si la connexion échoue :\n• vérifie ta connexion internet ;\n• patiente quelques secondes et réessaie (le serveur peut se réveiller après une période d’inactivité) ;\n• vérifie l’orthographe de ton e-mail.\nÀ l’inscription, un code de vérification est envoyé par e-mail.',
    ['password', 'otp'],
  ),
  _Intent(
    'password',
    'Mot de passe oublié',
    ['mot de passe', 'mdp', 'password', 'oublie', 'reinitialiser', 'changer le mot'],
    'Sur l’écran de connexion, touche « Mot de passe oublié », saisis ton e-mail : tu reçois un code à usage unique pour choisir un nouveau mot de passe.',
    ['otp'],
  ),
  _Intent(
    'otp',
    'Je ne reçois pas le code',
    ['code', 'otp', 'recois pas', 'recu', 'verification', 'mail', 'spam'],
    'Si le code n’arrive pas :\n• regarde dans les courriers indésirables (spam) ;\n• vérifie que l’adresse saisie est correcte ;\n• attends 1 à 2 minutes puis redemande un code ;\n• évite de redemander trop vite, seul le dernier code est valable.\nSi rien n’arrive, écris-nous avec le bouton « Écrire au support ».',
  ),
  _Intent(
    'publish',
    'Publier une vidéo ou une photo',
    ['publier', 'publication', 'poster', 'upload', 'televerser', 'ajouter une video', 'filmer', 'camera', 'photo', 'texte'],
    'Touche le bouton + au centre du menu. Tu peux filmer, importer plusieurs vidéos/photos ou créer une carte texte. Ensuite tu passes à l’édition (musique, durée, filtres), puis tu ajoutes une description, des hashtags et tu choisis qui peut voir la vidéo.',
    ['edit', 'music'],
  ),
  _Intent(
    'edit',
    'Montage et édition',
    ['montage', 'modifier', 'editer', 'edition', 'couper', 'decouper', 'scinder', 'vitesse', 'duree', 'filtre', 'recadrer', 'trim'],
    'Dans l’éditeur tu peux couper (scinder) un clip, changer sa vitesse et sa durée, dupliquer, supprimer, réordonner, appliquer des filtres, ajuster l’image et ajouter une musique. Plusieurs clips et photos se lisent à la suite comme une seule vidéo.',
    ['music'],
  ),
  _Intent(
    'music',
    'Musique et sons',
    ['musique', 'son', 'sons', 'chanson', 'audio', 'volume', 'musics', 'artiste'],
    'Dans la caméra ou l’éditeur, touche « Sons » pour chercher une musique REEM MUSIC et la mettre sur ta vidéo. Tu peux régler son volume par rapport au son d’origine. Si tu n’entends pas la musique après publication, vérifie que le son n’est pas coupé dans le lecteur.',
  ),
  _Intent(
    'live',
    'Live',
    ['live', 'direct', 'streamer', 'diffusion', 'lives'],
    'Pour lancer un live, passe par le menu de création puis « Live ». Autorise la caméra et le micro quand l’app le demande. Pour regarder un live, ouvre l’onglet Live ou le profil de la personne quand son cercle est actif.',
  ),
  _Intent(
    'messages',
    'Messages',
    ['message', 'messages', 'discussion', 'chat', 'ecrire', 'conversation', 'vocal', 'dm'],
    'Ouvre l’onglet Messages ou touche « Message » sur un profil. Tu peux envoyer du texte, des vocaux et des médias. Pour écrire à quelqu’un, il peut être nécessaire que vous soyez abonnés l’un à l’autre selon ses réglages de confidentialité.',
  ),
  _Intent(
    'money',
    'Portefeuille, cadeaux et paiements',
    ['portefeuille', 'wallet', 'argent', 'paiement', 'payer', 'retrait', 'retirer', 'cadeau', 'cadeaux', 'piece', 'pieces', 'coins', 'recharge', 'mobile money', 'orange', 'moov'],
    'Ton solde et tes opérations sont dans ton Portefeuille. Les paiements manuels sont validés après vérification : garde ta preuve de paiement. Un retrait ou une recharge peut prendre un peu de temps avant d’apparaître. En cas de problème, écris-nous avec la référence de l’opération.',
  ),
  _Intent(
    'market',
    'Boutique et articles',
    ['boutique', 'article', 'articles', 'acheter', 'vendre', 'produit', 'commande', 'marche'],
    'La boutique permet de découvrir et de publier des articles. Pour une commande ou un article, contacte directement le vendeur via ses messages. Un souci avec un vendeur ? Signale-le depuis son profil.',
  ),
  _Intent(
    'follow',
    'Abonnés et abonnements',
    ['abonne', 'abonnes', 'suivre', 'suivi', 'suivis', 'follow', 'followers', 'ami', 'amis', 'desabonner'],
    'Touche « Suivre » sur un profil. Deux personnes qui se suivent mutuellement deviennent amis. Sur ton profil, touche « Suivis » ou « Abonnés » pour voir et gérer tes listes.',
  ),
  _Intent(
    'report',
    'Signaler ou bloquer',
    ['signaler', 'signalement', 'bloquer', 'harcelement', 'abus', 'arnaque', 'inapproprie', 'contenu', 'insulte', 'fake', 'faux compte'],
    'Pour signaler une vidéo ou un profil, ouvre le menu « … » et choisis « Signaler ». Tu peux aussi bloquer la personne depuis son profil. Les signalements sont examinés par notre équipe de modération.',
  ),
  _Intent(
    'privacy',
    'Confidentialité et sécurité',
    ['confidentialite', 'prive', 'securite', 'securise', 'donnees', 'visibilite', 'public', 'supprimer mon compte', 'supprimer compte', 'suppression'],
    'Dans Paramètres > Confidentialité, tu choisis qui voit tes vidéos et qui peut te contacter. Chaque vidéo peut être publique, réservée aux amis ou privée. Pour supprimer ton compte, passe par Paramètres : l’action est définitive.',
  ),
  _Intent(
    'notif',
    'Notifications',
    ['notification', 'notifications', 'notif', 'alerte', 'push'],
    'Vérifie que les notifications sont autorisées pour REEM dans les réglages de ton téléphone, puis dans Paramètres > Notifications de l’app. Sur la version web, autorise aussi les notifications dans ton navigateur.',
  ),
  _Intent(
    'bug',
    'Lenteur ou bug',
    ['lent', 'lenteur', 'bug', 'plante', 'bloque', 'charge', 'chargement', 'erreur', 'marche pas', 'fonctionne pas', 'crash'],
    'Essaie dans l’ordre :\n• vérifie ta connexion internet ;\n• ferme puis rouvre l’app (ou recharge la page web) ;\n• mets l’app à jour ;\n• après une longue inactivité, le serveur peut mettre quelques secondes à répondre.\nSi le problème persiste, décris-le nous : écran concerné, ce que tu as fait, message d’erreur.',
  ),
  _Intent(
    'badge',
    'Badge vérifié',
    ['badge', 'verifie', 'verification du compte', 'certifie', 'creator', 'createur'],
    'Le badge est attribué aux comptes authentiques et actifs après examen. Complète ton profil (photo, bio), publie régulièrement et respecte les règles de la communauté.',
  ),
];

class _Msg {
  _Msg(this.text, {required this.mine, this.chips = const [], this.supportButton = false});

  final String text;
  final bool mine;
  final List<String> chips; // ids d’intentions proposées
  final bool supportButton;
}

class ContactScreen extends StatefulWidget {
  const ContactScreen({super.key});

  @override
  State<ContactScreen> createState() => _ContactScreenState();
}

class _ContactScreenState extends State<ContactScreen> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<_Msg> _messages = [];

  @override
  void initState() {
    super.initState();
    _messages.add(_Msg(
      'Bonjour 👋 Je suis l’assistant REEM. Dis-moi ce dont tu as besoin ou choisis un sujet ci-dessous.',
      mine: false,
      chips: const ['login', 'publish', 'music', 'money', 'messages', 'bug', 'report'],
    ));
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  static String _norm(String s) {
    const from = 'àâäáãçéèêëíìîïñóòôöõúùûüýÿœ';
    const to = 'aaaaaceeeeiiiinooooouuuuyyo';
    var out = s.toLowerCase();
    for (var i = 0; i < from.length; i++) {
      out = out.replaceAll(from[i], to[i]);
    }
    return out.replaceAll(RegExp(r'[^a-z0-9 ]'), ' ');
  }

  _Intent? _match(String text) {
    final q = ' ${_norm(text)} ';
    _Intent? best;
    var bestScore = 0;
    for (final intent in _intents) {
      var score = 0;
      for (final k in intent.keywords) {
        if (q.contains(' $k ') || q.contains(k)) score += k.contains(' ') ? 3 : 2;
      }
      if (score > bestScore) {
        bestScore = score;
        best = intent;
      }
    }
    return bestScore > 0 ? best : null;
  }

  void _reply(_Intent? intent) {
    setState(() {
      if (intent == null) {
        _messages.add(_Msg(
          'Je n’ai pas bien compris. Choisis un sujet ou reformule avec d’autres mots. Si tu préfères, écris directement à notre équipe.',
          mine: false,
          chips: const ['login', 'publish', 'money', 'bug', 'report'],
          supportButton: true,
        ));
      } else {
        _messages.add(_Msg(intent.answer, mine: false, chips: intent.followUps, supportButton: false));
        _messages.add(_Msg('Est-ce que cela répond à ta question ?', mine: false, chips: const ['_yes', '_no']));
      }
    });
    _scrollDown();
  }

  void _send(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    _input.clear();
    setState(() => _messages.add(_Msg(t, mine: true)));
    _reply(_match(t));
  }

  void _chip(String id) {
    if (id == '_yes') {
      setState(() {
        _messages.add(_Msg('Oui, merci !', mine: true));
        _messages.add(_Msg('Avec plaisir ! N’hésite pas si tu as une autre question.', mine: false, chips: const ['login', 'publish', 'money', 'bug']));
      });
      _scrollDown();
      return;
    }
    if (id == '_no') {
      setState(() {
        _messages.add(_Msg('Pas vraiment', mine: true));
        _messages.add(_Msg('Désolé. Précise ta question avec d’autres mots, ou contacte directement notre équipe.', mine: false, supportButton: true));
      });
      _scrollDown();
      return;
    }
    final intent = _intents.firstWhere((i) => i.id == id);
    setState(() => _messages.add(_Msg(intent.label, mine: true)));
    _reply(intent);
  }

  Future<void> _mailSupport() async {
    final history = _messages.where((m) => m.mine).map((m) => '- ${m.text}').join('\n');
    final uri = Uri(
      scheme: 'mailto',
      path: kSupportEmail,
      queryParameters: {
        'subject': 'Aide REEM',
        'body': 'Bonjour,\n\nMon problème :\n\n\n---\nMes questions dans l’assistant :\n$history',
      },
    );
    var ok = false;
    try {
      ok = await launchUrl(uri);
    } catch (_) {}
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Écris-nous à $kSupportEmail')));
    }
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent + 200, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = context.reem;
    return Scaffold(
      appBar: AppBar(title: const Text('Contactez-nous')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            children: [
              Expanded(
                child: ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                  itemCount: _messages.length,
                  itemBuilder: (context, i) => _bubble(_messages[i], i == _messages.length - 1),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _input,
                          textInputAction: TextInputAction.send,
                          onSubmitted: _send,
                          style: TextStyle(color: r.text),
                          decoration: InputDecoration(
                            hintText: 'Pose ta question…',
                            filled: true,
                            fillColor: r.surfaceHigh,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        style: IconButton.styleFrom(backgroundColor: ReemColors.primary),
                        onPressed: () => _send(_input.text),
                        icon: const Icon(Icons.send_rounded, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble(_Msg m, bool isLast) {
    final r = context.reem;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: m.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            constraints: const BoxConstraints(maxWidth: 520),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: m.mine ? ReemColors.primary : r.surfaceHigh,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(m.text, style: TextStyle(color: m.mine ? Colors.white : r.text, height: 1.35, fontSize: 14.5)),
          ),
          if (isLast && (m.chips.isNotEmpty || m.supportButton))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final id in m.chips)
                    ActionChip(
                      label: Text(switch (id) {
                        '_yes' => 'Oui, merci',
                        '_no' => 'Non',
                        _ => _intents.firstWhere((i) => i.id == id).label,
                      }),
                      onPressed: () => _chip(id),
                    ),
                  if (m.supportButton)
                    ActionChip(
                      avatar: const Icon(Icons.mail_outline_rounded, size: 18),
                      label: const Text('Écrire au support'),
                      onPressed: _mailSupport,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
