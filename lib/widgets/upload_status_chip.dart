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
  @override
  void initState() {
    super.initState();
    UploadTasks.publishedTick.addListener(_published);
  }

  @override
  void dispose() {
    UploadTasks.publishedTick.removeListener(_published);
    super.dispose();
  }

  void _published() => widget.onPublished?.call();

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        Positioned(
          top: MediaQuery.paddingOf(context).top + 8,
          left: 0,
          right: 0,
          child: ValueListenableBuilder<UploadJob?>(
            valueListenable: UploadTasks.current,
            builder: (context, job, _) {
              return AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutBack,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(begin: const Offset(0, -1), end: Offset.zero).animate(animation),
                    child: child,
                  ),
                ),
                child: job == null
                    ? const SizedBox.shrink(key: ValueKey('none'))
                    : Center(key: ValueKey(job.phase), child: _Pill(job: job)),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.job});

  final UploadJob job;

  @override
  Widget build(BuildContext context) {
    final uploading = job.phase == UploadPhase.uploading;
    final success = job.phase == UploadPhase.success;

    final Widget leading;
    if (uploading) {
      leading = SizedBox(
        width: 26,
        height: 26,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CircularProgressIndicator(
              value: job.progress <= 0.01 ? null : job.progress,
              strokeWidth: 3,
              color: ReemColors.accent,
              backgroundColor: Colors.white24,
            ),
            Text(
              '${(job.progress * 100).round()}',
              style: const TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      );
    } else if (success) {
      leading = const Icon(Icons.check_circle_rounded, color: Color(0xFF3DDC84), size: 26);
    } else {
      leading = const Icon(Icons.error_rounded, color: Color(0xFFFF5470), size: 26);
    }

    final text = uploading ? job.label : (job.message ?? '');

    return Material(
      color: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 340),
        padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
        decoration: BoxDecoration(
          color: const Color(0xE61A1030),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 6)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            leading,
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
            if (job.phase == UploadPhase.error) ...[
              const SizedBox(width: 8),
              GestureDetector(
                onTap: UploadTasks.retry,
                child: const Text(
                  'Réessayer',
                  style: TextStyle(color: ReemColors.accent, fontSize: 13, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: UploadTasks.dismiss,
                child: const Icon(Icons.close_rounded, color: Colors.white70, size: 18),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
