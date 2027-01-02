import 'package:flutter/material.dart';

import '../services/upload_tasks.dart';
import '../theme/reem_theme.dart';

/// Enveloppe l'accueil : affiche en haut une petite pastille
///  - cercle de progression pendant l'envoi,
///  - « Publication réussie » à la fin,
///  - message d'erreur avec « Réessayer » si ça échoue.
/// [onPublished] est appelé quand une publication réussit (pour rafraîchir le fil).
class UploadStatusHost extends StatefulWidget {
  const UploadStatusHost({super.key, required this.child, this.onPublished});

  final Widget child;
  final VoidCallback? onPublished;

  @override
  State<UploadStatusHost> createState() => _UploadStatusHostState();
}

class _UploadStatusHostState extends State<UploadStatusHost> {
  String? _lastError;

  @override
  void initState() {
    super.initState();
    UploadTasks.publishedTick.addListener(_published);
    UploadTasks.current.addListener(_statusChanged);
  }

  void _statusChanged() {
    final job = UploadTasks.current.value;
    if (!mounted || job?.phase != UploadPhase.error || job?.message == _lastError) return;
    _lastError = job?.message;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(job?.message ?? 'La publication a échoué.'),
        action: SnackBarAction(label: 'Réessayer', onPressed: UploadTasks.retry),
      ));
    });
  }

  @override
  void dispose() {
    UploadTasks.publishedTick.removeListener(_published);
    UploadTasks.current.removeListener(_statusChanged);
    super.dispose();
  }

  void _published() => widget.onPublished?.call();

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        Positioned(
          top: MediaQuery.paddingOf(context).top,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: ValueListenableBuilder<UploadJob?>(
            valueListenable: UploadTasks.current,
            builder: (context, job, _) {
              if (job == null) return const SizedBox.shrink();
              final color = switch (job.phase) {
                UploadPhase.uploading => ReemColors.accent,
                UploadPhase.success => const Color(0xFF3DDC84),
                UploadPhase.error => const Color(0xFFFF5470),
              };
              return SizedBox(
                height: 2,
                child: LinearProgressIndicator(
                  value: job.phase == UploadPhase.uploading
                      ? (job.progress <= 0.01 ? null : job.progress)
                      : 1,
                  color: color,
                  backgroundColor: Colors.transparent,
                ),
              );
            },
            ),
          ),
        ),
      ],
    );
  }
}

