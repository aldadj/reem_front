import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/video.dart' as app_models;
import '../screens/login_screen.dart';
import '../services/inbox_service.dart';
import '../services/reem_audio.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';

/// Lien partagé pour une vidéo.
/// Le lien pointe vers REEM et plus vers le fichier vidéo.
const String kReemWebUrl = 'https://reem-front.pages.dev';

/// Lien REEM : il ouvre REEM (l'appli ou le site) directement sur cette vidéo, comme TikTok.
String videoShareLink(app_models.Video video) => '$kReemWebUrl/?v=${video.id}';

/// Menu qui remonte du bas quand on maintient le doigt sur une vidéo.
Future<void> showVideoActionsSheet(
  BuildContext context, {
  required app_models.Video video,
  required double playbackRate,
  required ValueChanged<double> onRate,
  required bool autoNext,
  required ValueChanged<bool> onAutoNext,
  required bool Function() isFavorited,
  required Future<void> Function() onToggleFavorite,
  required double volume,
  required ValueChanged<double> onVolume,
  VoidCallback? onDownload,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor:
        Colors.black54, // fond légèrement assombri derrière la feuille
    builder: (_) => DraggableScrollableSheet(
      // S'ouvre sur la moitié de l'écran ; on tire vers le haut pour voir la suite
      initialChildSize: 0.56,
      minChildSize: 0.38,
      maxChildSize: 0.9,
      snap: true,
      snapSizes: const [0.56, 0.9],
      expand: false,
      builder: (context, scrollController) => _VideoActionsSheet(
        scrollController: scrollController,
        video: video,
        playbackRate: playbackRate,
        onRate: onRate,
        autoNext: autoNext,
        onAutoNext: onAutoNext,
        isFavorited: isFavorited,
        onToggleFavorite: onToggleFavorite,
        volume: volume,
        onVolume: onVolume,
        onDownload: onDownload,
      ),
    ),
  );
}

enum _SendState { idle, sending, sent, failed }

class _VideoActionsSheet extends StatefulWidget {
  const _VideoActionsSheet({
    required this.scrollController,
    required this.video,
    required this.playbackRate,
    required this.onRate,
    required this.autoNext,
    required this.onAutoNext,
    required this.isFavorited,
    required this.onToggleFavorite,
    required this.volume,
    required this.onVolume,
    this.onDownload,
  });

  final ScrollController scrollController;
  final app_models.Video video;
  final double playbackRate;
  final ValueChanged<double> onRate;
  final bool autoNext;
  final ValueChanged<bool> onAutoNext;
  final bool Function() isFavorited;
  final Future<void> Function() onToggleFavorite;
  final double volume;
  final ValueChanged<double> onVolume;
  final VoidCallback? onDownload;

  @override
  State<_VideoActionsSheet> createState() => _VideoActionsSheetState();
}

class _VideoActionsSheetState extends State<_VideoActionsSheet> {
  static const _rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
  static const int _maxVisibleFriends = 8;

  final InboxService _inbox = InboxService();
  final SessionManager _session = SessionManager();

  List<Map<String, dynamic>> _friends = [];
  bool _loadingFriends = true;
  bool _friendsLoaded = false;
  bool _friendsFailed = false;
  final Map<int, _SendState> _sendStates = {};

  late double _rate = widget.playbackRate;
  late bool _autoNext = widget.autoNext;
  late bool _favorited = widget.isFavorited();
  late double _volume = widget.volume;

  bool _copied = false;
  String? _hint;

  bool get _signedIn => _session.isAuthenticated;

  bool get _isOwnVideo {
    final me = _session.currentUser?['id'];
    return me != null && '$me' == '${widget.video.authorId}';
  }

  @override
  void initState() {
    super.initState();
    if (_signedIn) _loadFriends();
  }

  Future<void> _loadFriends() async {
    if (mounted) {
      setState(() {
        _loadingFriends = true;
        _friendsFailed = false;
      });
    }
    final list = await _inbox.fetchFriends();
    if (!mounted) return;
    setState(() {
      _friends = (list ?? const <dynamic>[])
          .whereType<Map>()
          .map((f) => Map<String, dynamic>.from(f))
          .toList();
      _loadingFriends = false;
      _friendsLoaded = true;
      _friendsFailed = list == null;
    });
  }

  String get _link => videoShareLink(widget.video);

  String get _shareText => '${widget.video.title}\n$_link';

  // ---------------------------------------------------------------------------
  // ACTIONS
  // ---------------------------------------------------------------------------

  Future<void> _sendTo(
    Map<String, dynamic> friend, [
    VoidCallback? refresh,
  ]) async {
    final id = int.tryParse('${friend['id']}');
    if (id == null || _sendStates[id] == _SendState.sending) return;

    void change(_SendState state) {
      if (!mounted) return;
      setState(() => _sendStates[id] = state);
      refresh?.call();
    }

    change(_SendState.sending);
    final ok = await _inbox.sendVideoToUser(id, widget.video, _link);
    if (ok) HapticFeedback.lightImpact();
    change(ok ? _SendState.sent : _SendState.failed);
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: _link));
    if (!mounted) return;
    setState(() {
      _copied = true;
      _hint = null;
    });
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _nativeShare() async {
    await SharePlus.instance.share(
      ShareParams(text: _shareText, subject: widget.video.title),
    );
  }

  Future<void> _facebook() async {
    final url = Uri.parse(
      'https://www.facebook.com/sharer/sharer.php?u=${Uri.encodeComponent(_link)}',
    );
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    await _nativeShare();
  }

  Future<void> _whatsapp() async {
    final url = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(_shareText)}');
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    await _nativeShare();
  }

  // Instagram n'accepte pas de lien venant d'une autre application : on copie le lien
  // et on ouvre Instagram pour le coller dans un message ou une story.
  Future<void> _instagram() async {
    await Clipboard.setData(ClipboardData(text: _link));
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse('instagram://app'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
    if (!mounted) return;
    if (opened) {
      setState(() => _hint = 'Lien copié : colle-le dans Instagram.');
    } else {
      await _nativeShare();
    }
  }

  void _goToLogin() {
    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  Future<void> _toggleFavorite() async {
    if (!_signedIn) {
      _goToLogin();
      return;
    }
    await widget.onToggleFavorite();
    if (mounted) setState(() => _favorited = widget.isFavorited());
  }

  Future<void> _report() async {
    if (!_signedIn) {
      _goToLogin();
      return;
    }

    final reason = await showModalBottomSheet<String>(
      context: context,
      barrierColor: Colors.black54,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Pourquoi signales-tu cette vidéo ?',
                  style: TextStyle(
                    color: sheetContext.reem.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            for (final option in const [
              ('spam', 'Spam ou arnaque'),
              ('inappropriate', 'Contenu inapproprié ou sexuel'),
              ('violence', 'Violence ou danger'),
              ('hate', 'Haine ou harcèlement'),
              ('misinformation', 'Fausse information'),
              ('other', 'Autre raison'),
            ])
              ListTile(
                title: Text(
                  option.$2,
                  style: TextStyle(color: sheetContext.reem.text),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: sheetContext.reem.textMuted,
                ),
                onTap: () => Navigator.pop(sheetContext, option.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (reason == null || !mounted) return;

    final error = await _inbox.reportVideo(widget.video.id, reason);
    if (!mounted) return;
    setState(() => _hint = error ?? 'Merci, ton signalement a été envoyé.');
  }

  void _openAllFriends() {
    var query = '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: Colors.black54,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setInner) {
          final shown = _friends.where((f) {
            final text = '${f['name']} ${f['username'] ?? ''}'.toLowerCase();
            return text.contains(query.toLowerCase());
          }).toList();

          return SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.8,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    onChanged: (value) => setInner(() => query = value),
                    decoration: const InputDecoration(
                      hintText: 'Rechercher un ami',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                ),
                Expanded(
                  child: shown.isEmpty
                      ? Center(
                          child: Text(
                            'Aucun ami trouvé',
                            style: TextStyle(color: context.reem.textMuted),
                          ),
                        )
                      : ListView.builder(
                          itemCount: shown.length,
                          itemBuilder: (context, index) {
                            final friend = shown[index];
                            final id = int.tryParse('${friend['id']}') ?? -1;
                            final state = _sendStates[id] ?? _SendState.idle;
                            return ListTile(
                              leading: _avatar(friend, 22),
                              title: Text(
                                '${friend['name']}',
                                style: TextStyle(
                                  color: context.reem.text,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle:
                                  (friend['username'] ?? '').toString().isEmpty
                                  ? null
                                  : Text(
                                      '@${friend['username']}',
                                      style: TextStyle(
                                        color: context.reem.textMuted,
                                      ),
                                    ),
                              trailing: SizedBox(
                                width: 92,
                                child: ElevatedButton(
                                  onPressed:
                                      state == _SendState.sending ||
                                          state == _SendState.sent
                                      ? null
                                      : () => _sendTo(
                                          friend,
                                          () => setInner(() {}),
                                        ),
                                  style: ElevatedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 8,
                                    ),
                                  ),
                                  child: state == _SendState.sending
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : Text(
                                          state == _SendState.sent
                                              ? 'Envoyé'
                                              : state == _SendState.failed
                                              ? 'Réessayer'
                                              : 'Envoyer',
                                        ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // BRIQUES D'INTERFACE
  // ---------------------------------------------------------------------------

  Widget _avatar(Map<String, dynamic> friend, double radius) {
    final photo = absoluteMediaUrl(friend['profile_photo_path']?.toString());
    final name = '${friend['name'] ?? '?'}';
    return CircleAvatar(
      radius: radius,
      backgroundColor: context.reem.surfaceHigh,
      backgroundImage: photo != null ? NetworkImage(photo) : null,
      child: photo == null
          ? Text(
              name.isNotEmpty ? name[0].toUpperCase() : '?',
              style: TextStyle(
                color: context.reem.text,
                fontWeight: FontWeight.w700,
                fontSize: radius * 0.8,
              ),
            )
          : null,
    );
  }

  Widget _title(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Text(
        text,
        style: TextStyle(
          color: context.reem.text,
          fontSize: 15,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _friendTile(Map<String, dynamic> friend) {
    final id = int.tryParse('${friend['id']}') ?? -1;
    final state = _sendStates[id] ?? _SendState.idle;

    return GestureDetector(
      onTap: () => _sendTo(friend),
      child: SizedBox(
        width: 68,
        child: Column(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                _avatar(friend, 28),
                if (state != _SendState.idle)
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: state == _SendState.failed
                            ? ReemColors.like.withValues(alpha: 0.75)
                            : Colors.black54,
                      ),
                      child: Center(
                        child: state == _SendState.sending
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                  color: Colors.white,
                                ),
                              )
                            : Icon(
                                state == _SendState.sent
                                    ? Icons.check_rounded
                                    : Icons.refresh_rounded,
                                color: Colors.white,
                                size: 26,
                              ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${friend['name']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.reem.text, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _friendsSection() {
    if (!_signedIn) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          'Connecte-toi pour envoyer cette vidéo à tes amis dans REEM.',
          style: TextStyle(color: context.reem.textSecondary),
        ),
      );
    }
    if (_loadingFriends || !_friendsLoaded) {
      return const SizedBox(
        height: 80,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
      );
    }
    if (_friendsFailed) {
      return Row(
        children: [
          Expanded(
            child: Text(
              'Impossible de charger tes amis.',
              style: TextStyle(color: context.reem.textSecondary),
            ),
          ),
          TextButton(onPressed: _loadFriends, child: const Text('Réessayer')),
        ],
      );
    }
    if (_friends.isEmpty) {
      return Text(
        'Tes amis sont les personnes que tu suis et qui te suivent aussi. Tu n’en as pas encore.',
        style: TextStyle(color: context.reem.textSecondary, height: 1.35),
      );
    }

    final visible = _friends.take(_maxVisibleFriends).toList();
    return SizedBox(
      height: 92,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final friend in visible) ...[
            _friendTile(friend),
            const SizedBox(width: 6),
          ],
          if (_friends.length > _maxVisibleFriends)
            GestureDetector(
              onTap: _openAllFriends,
              child: SizedBox(
                width: 68,
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 28,
                      backgroundColor: context.reem.surfaceHigh,
                      child: Icon(Icons.apps_rounded, color: context.reem.text),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Voir tous',
                      style: TextStyle(color: context.reem.text, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _roundAction({
    required Widget icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
    Gradient? gradient,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 68,
        child: Column(
          children: [
            Container(
              width: 50,
              height: 48,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(15),
                color: gradient == null
                    ? (color ?? context.reem.surfaceHigh)
                    : null,
                gradient: gradient,
                border: Border.all(color: Colors.white.withValues(alpha: .08)),
              ),
              child: Center(child: icon),
            ),
            const SizedBox(height: 7),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context.reem.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shareSection() {
    Widget app(IconData icon, String label, VoidCallback onTap, {Color? color, Gradient? gradient}) {
      return GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 66,
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: gradient == null ? (color ?? context.reem.surfaceHigh) : null,
                  gradient: gradient,
                  boxShadow: [
                    BoxShadow(
                      color: (color ?? ReemColors.primary).withValues(alpha: .28),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(icon, color: Colors.white, size: 26),
              ),
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.reem.textSecondary, fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      );
    }

    return SizedBox(
      height: 84,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          app(_copied ? Icons.check_rounded : Icons.link_rounded, _copied ? 'Copié !' : 'Copier', _copyLink,
              gradient: ReemColors.gradient),
          app(Icons.chat_rounded, 'WhatsApp', _whatsapp, color: const Color(0xFF25D366)),
          app(Icons.facebook_rounded, 'Facebook', _facebook, color: const Color(0xFF1877F2)),
          app(
            Icons.photo_camera_outlined,
            'Instagram',
            _instagram,
            gradient: const LinearGradient(
              colors: [Color(0xFF8A3AB9), Color(0xFFE95950), Color(0xFFFCAF45)],
              begin: Alignment.bottomLeft,
              end: Alignment.topRight,
            ),
          ),
          app(Icons.ios_share_rounded, 'Plus', _nativeShare, color: const Color(0xFF3A3050)),
        ],
      ),
    );
  }

  Widget _speedSection() {
    String label(double rate) {
      if (rate == 1.0) return '1x';
      if (rate == 2.0) return '2x';
      return '${rate.toString().replaceAll('.', ',')}x';
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final rate in _rates)
          ChoiceChip(
            label: Text(label(rate)),
            selected: _rate == rate,
            showCheckmark: false,
            selectedColor: ReemColors.primary,
            backgroundColor: context.reem.surfaceHigh,
            side: BorderSide.none,
            labelStyle: TextStyle(
              color: _rate == rate ? Colors.white : context.reem.text,
              fontWeight: FontWeight.w700,
            ),
            onSelected: (_) {
              setState(() => _rate = rate);
              widget.onRate(rate); // appliquée tout de suite à la vidéo
            },
          ),
      ],
    );
  }

  Widget _actionTile({
    required IconData icon,
    required String title,
    required VoidCallback? onTap,
    Color? color,
    Widget? trailing,
  }) {
    final tint = color ?? context.reem.text;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Icon(icon, color: tint),
      title: Text(
        title,
        style: TextStyle(color: tint, fontWeight: FontWeight.w600),
      ),
      trailing: trailing,
      onTap: onTap,
    );
  }

  Widget _quick(IconData icon, String label, VoidCallback onTap, {Color? color, bool active = false}) {
    final c = color ?? context.reem.text;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: active ? c.withValues(alpha: .16) : context.reem.surfaceHigh,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: active ? c.withValues(alpha: .55) : Colors.white.withValues(alpha: .06)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: c, size: 24),
              const SizedBox(height: 5),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }

  bool _showPlayback = false;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final isMobile = MediaQuery.sizeOf(context).width < 768;
    final palette = context.reem;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.alphaBlend(ReemColors.primary.withValues(alpha: .16), palette.surface), palette.surface],
          stops: const [0, .45],
        ),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        border: Border.all(color: Colors.white.withValues(alpha: .08)),
      ),
      child: Column(
        children: [
          Center(
            child: Container(
              width: 42,
              height: 5,
              margin: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .28),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              controller: widget.scrollController,
              padding: EdgeInsets.fromLTRB(18, 14, 18, 18 + bottomInset),
              children: [
                // Carte de la vidéo
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: const BoxDecoration(shape: BoxShape.circle, gradient: ReemColors.gradient),
                      child: CircleAvatar(
                        radius: 20,
                        backgroundColor: palette.surfaceHigh,
                        child: Text(
                          widget.video.username.isEmpty ? 'R' : widget.video.username[0].toUpperCase(),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Partager',
                              style: TextStyle(color: palette.text, fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -.3)),
                          Text(
                            '@${widget.video.username}${widget.video.title.isEmpty ? '' : ' · ${widget.video.title}'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: palette.textMuted, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Fermer',
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(Icons.close_rounded, color: palette.textMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(child: _sectionHeading('Envoyer à un ami')),
                    if (_signedIn && _friends.length > _maxVisibleFriends)
                      TextButton(onPressed: _openAllFriends, child: const Text('Voir tous')),
                  ],
                ),
                const SizedBox(height: 6),
                _friendsSection(),
                const SizedBox(height: 18),
                _sectionHeading('Partager via'),
                const SizedBox(height: 10),
                _shareSection(),
                if (_hint != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(_hint!, style: const TextStyle(color: ReemColors.primary, fontWeight: FontWeight.w600)),
                  ),
                const SizedBox(height: 16),
                // Actions rapides
                Row(
                  children: [
                    _quick(
                      _favorited ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                      _favorited ? 'Enregistrée' : 'Favoris',
                      _toggleFavorite,
                      color: _favorited ? ReemColors.gold : null,
                      active: _favorited,
                    ),
                    const SizedBox(width: 8),
                    if (widget.onDownload != null) ...[
                      _quick(Icons.download_rounded, 'Télécharger', () {
                        Navigator.pop(context);
                        widget.onDownload!();
                      }),
                      const SizedBox(width: 8),
                    ],
                    _quick(
                      Icons.tune_rounded,
                      'Lecture',
                      () => setState(() => _showPlayback = !_showPlayback),
                      color: ReemColors.primary,
                      active: _showPlayback,
                    ),
                    if (!_isOwnVideo) ...[
                      const SizedBox(width: 8),
                      _quick(Icons.flag_outlined, 'Signaler', _report, color: ReemColors.like),
                    ],
                  ],
                ),
                // Réglages de lecture : repliés par défaut pour garder la feuille courte
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: !_showPlayback
                      ? const SizedBox(width: double.infinity)
                      : Container(
                          margin: const EdgeInsets.only(top: 12),
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                          decoration: BoxDecoration(color: palette.surfaceHigh, borderRadius: BorderRadius.circular(18)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Vitesse', style: TextStyle(color: palette.text, fontWeight: FontWeight.w800)),
                              const SizedBox(height: 8),
                              _speedSection(),
                              const SizedBox(height: 4),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: Text('Défilement automatique',
                                    style: TextStyle(color: palette.text, fontWeight: FontWeight.w700)),
                                value: _autoNext,
                                onChanged: (value) {
                                  setState(() => _autoNext = value);
                                  widget.onAutoNext(value);
                                },
                              ),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: Text('Sous-titres', style: TextStyle(color: palette.text, fontWeight: FontWeight.w700)),
                                value: ReemAudio.subtitles.value,
                                onChanged: (value) {
                                  ReemAudio.subtitles.value = value;
                                  setState(() {});
                                },
                              ),
                              if (!isMobile) ...[
                                SwitchListTile.adaptive(
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: Text('Couper le son', style: TextStyle(color: palette.text, fontWeight: FontWeight.w700)),
                                  value: ReemAudio.muted.value,
                                  onChanged: (value) {
                                    ReemAudio.muted.value = value;
                                    setState(() {});
                                  },
                                ),
                                Row(
                                  children: [
                                    Icon(Icons.volume_up_rounded, color: palette.textMuted),
                                    Expanded(
                                      child: Slider(
                                        min: 0,
                                        max: 100,
                                        value: _volume.clamp(0, 100),
                                        onChanged: (value) {
                                          setState(() => _volume = value);
                                          widget.onVolume(value);
                                        },
                                      ),
                                    ),
                                    Text('${_volume.round()}%', style: TextStyle(color: palette.textMuted, fontSize: 12)),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeading(String text) => Text(
        text,
        style: TextStyle(
          color: context.reem.text,
          fontSize: 15,
          fontWeight: FontWeight.w800,
        ),
      );
}
