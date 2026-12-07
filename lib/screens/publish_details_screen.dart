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

  void _publish() {
    if (!SessionManager().isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tu dois être connecté pour publier une vidéo.')),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    UploadTasks.publishVideo(
      description: _caption.text,
      visibility: _visibility,
      prepare: widget.prepare,
      extraFields: widget.extraFields,
    );
    // Retour immédiat à l'accueil : la pastille de progression montre le montage puis l'envoi
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Widget _defaultCover() {
    return Container(
      width: 96,
      height: 134,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [ReemColors.primary, Color(0xFF3A1F7A), ReemColors.accent],
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: const Icon(Icons.movie_creation_rounded, color: Colors.white, size: 34),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ReemTheme.dark(),
      child: Scaffold(
        backgroundColor: const Color(0xFF06030F),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          title: const Text('Nouvelle publication', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white),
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
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          PublishForm(
                            captionController: _caption,
                            visibility: _visibility,
                            cover: widget.cover ?? _defaultCover(),
                            onVisibilityChanged: (value) => setState(() => _visibility = value),
                          ),
                          if (widget.summary.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                const Icon(Icons.movie_creation_outlined, color: Colors.white54, size: 16),
                                const SizedBox(width: 6),
                                Text(widget.summary, style: const TextStyle(color: Colors.white54, fontSize: 12.5)),
                              ],
                            ),
                          ],
                          if (widget.musicLabel.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                const Icon(Icons.music_note_rounded, color: ReemColors.accent, size: 16),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(widget.musicLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 12),
                          const Text(
                            'Le montage se fait en arrière-plan après « Publier » : tu peux continuer à utiliser l\'app.',
                            style: TextStyle(color: Colors.white38, fontSize: 12.5, height: 1.35),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => Navigator.of(context).pop(false),
                            icon: const Icon(Icons.arrow_back_rounded, size: 20),
                            label: const Text('Retour'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: DecoratedBox(
                            decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(14)),
                            child: ElevatedButton.icon(
                              onPressed: _publish,
                              icon: const Icon(Icons.publish_rounded),
                              label: const Text('Publier'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.transparent,
                                shadowColor: Colors.transparent,
                              ),
                            ),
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
      ),
    );
  }
}
