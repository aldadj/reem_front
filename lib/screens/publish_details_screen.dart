import 'package:flutter/material.dart';

import '../services/session_manager.dart';
import '../services/upload_tasks.dart';
import '../theme/reem_theme.dart';
import '../widgets/publish_form.dart';

/// Fenêtre « Suivant » : on renseigne la description et la visibilité tout de suite.
/// Le montage de la vidéo (lent) ne se fait PAS ici : il se fait en arrière-plan quand on
/// appuie sur « Publier », puis la vidéo est envoyée. On revient à l'accueil immédiatement.
class PublishDetailsScreen extends StatefulWidget {
  const PublishDetailsScreen({
    super.key,
    required this.prepare,
    this.summary = '',
    this.cover,
    this.extraFields = const {},
    this.musicLabel = '',
  });

  /// Monte la vidéo finale (appelé en arrière-plan, après « Publier »)
  final Future<PreparedMedia?> Function() prepare;

  /// Petit texte sous l'aperçu (ex. « 3 clips · 0:45 »)
  final String summary;

  /// Image d'aperçu facultative
  final Widget? cover;

  /// Champs envoyés avec la vidéo (morceau REEM MUSIC, passage, volumes)
  final Map<String, String> extraFields;

  /// Titre du morceau affiché sous l'aperçu (vide = aucune musique)
  final String musicLabel;

  @override
  State<PublishDetailsScreen> createState() => _PublishDetailsScreenState();
}

class _PublishDetailsScreenState extends State<PublishDetailsScreen> {
  final TextEditingController _caption = TextEditingController();
  String _visibility = 'public';

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  void _publish([String? visibility]) {
    if (!SessionManager().isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tu dois être connecté pour publier une vidéo.')),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    UploadTasks.publishVideo(
      description: _caption.text,
      visibility: visibility ?? _visibility,
      prepare: widget.prepare,
      extraFields: widget.extraFields,
    );
    // Retour immédiat à l'accueil : la pastille de progression montre le montage puis l'envoi
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Grand aperçu de la maquette, avec le bouton « Modifier » (retour au montage).
  Widget _preview() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 220,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.cover != null
                ? FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: widget.cover)
                : const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [ReemColors.violetDeep, ReemColors.primary, ReemColors.pink],
                      ),
                    ),
                    child: Icon(Icons.movie_creation_rounded, color: Colors.white, size: 56),
                  ),
            Positioned(
              right: 10,
              top: 10,
              child: TextButton.icon(
                onPressed: () => Navigator.of(context).pop(false),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Modifier'),
                style: TextButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: context.reem.textMuted, fontSize: 12.5, height: 1.35);
    return Scaffold(
      backgroundColor: context.reem.background,
      appBar: AppBar(
        centerTitle: true,
        title: const Text('Créer une vidéo', style: TextStyle(fontWeight: FontWeight.bold)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new),
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      _preview(),
                      if (widget.summary.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(widget.summary, style: muted),
                      ],
                      if (widget.musicLabel.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text('♪ ${widget.musicLabel}', maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                      ],
                      const SizedBox(height: 16),
                      PublishForm(
                        captionController: _caption,
                        visibility: _visibility,
                        onVisibilityChanged: (value) => setState(() => _visibility = value),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Le montage se fait en arrière-plan après « Publier » : tu peux continuer à utiliser l\'app.',
                        style: muted,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _publish('draft'),
                          icon: const Icon(Icons.drafts_outlined),
                          label: const Text('Brouillon'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => _publish(),
                          icon: const Icon(Icons.send_rounded),
                          label: const Text('Publier'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
