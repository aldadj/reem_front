import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:livekit_client/livekit_client.dart';

import '../services/live_service.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import 'auth_screen.dart';
import 'economy_screens.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Entrées : passer en direct / regarder un live
// ─────────────────────────────────────────────────────────────────────────────

/// Demande un titre (facultatif), démarre le live côté serveur puis ouvre l'écran du présentateur.
Future<void> goLiveFlow(
  BuildContext context, {
  String? title,
  Future<void> Function()? beforeHost,
  Future<void> Function()? afterHost,
}) async {
  if (!SessionManager().isAuthenticated) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const AuthScreen()));
    return;
  }
  var t = title;
  if (t == null) {
    final c = TextEditingController();
    t = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ReemColors.surface,
        title: const Text('Passer en direct'),
        content: TextField(
          controller: c,
          maxLength: 120,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Titre de ton live (facultatif)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Démarrer')),
        ],
      ),
    );
    if (t == null) return;
  }
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    final session = await LiveService().start(t);
    if (!context.mounted) return;
    await beforeHost?.call();
    if (!context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => LiveHostScreen(session: session)));
    await afterHost?.call();
    LiveRegistry.refresh();
  } on LiveException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

Future<void> openLive(BuildContext context, LiveInfo live) {
  return Navigator.push(context, MaterialPageRoute(builder: (_) => LiveViewerScreen(live: live)));
}

// ─────────────────────────────────────────────────────────────────────────────
// Briques communes
// ─────────────────────────────────────────────────────────────────────────────

class _ChatMsg {
  _ChatMsg(this.name, this.text);
  final String name;
  final String text;
}

class _Heart {
  _Heart(this.id, this.dx);
  final int id;
  final double dx;
}

class _GiftFx {
  _GiftFx(this.id, this.emoji, this.text);
  final int id;
  final String emoji;
  final String text;
}

/// Bandeaux de cadeaux reçus (en haut à gauche) + gros emoji qui monte
class _GiftOverlay extends StatelessWidget {
  const _GiftOverlay(this.items);
  final List<_GiftFx> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: Stack(
        children: [
          Positioned(
            left: 12,
            top: MediaQuery.paddingOf(context).top + 64,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final g in items.take(3))
                  Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.fromLTRB(12, 6, 14, 6),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [Color(0xCC8F55FF), Color(0xCCFF8A2B)]),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(g.emoji, style: const TextStyle(fontSize: 22)),
                      const SizedBox(width: 8),
                      Text(g.text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                    ]),
                  ),
              ],
            ),
          ),
          Center(
            child: TweenAnimationBuilder<double>(
              key: ValueKey(items.last.id),
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 1600),
              builder: (context, t, _) => Opacity(
                opacity: (1 - t).clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, -140 * t),
                  child: Transform.scale(scale: 0.6 + t, child: Text(items.last.emoji, style: const TextStyle(fontSize: 110))),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sur grand écran : cadre vertical 9:16 centré (comme une vidéo TikTok)
Widget _liveFrame(Widget child) {
  return LayoutBuilder(builder: (context, box) {
    final wide = box.maxWidth > 560 && box.maxWidth / box.maxHeight > 0.8;
    if (!wide) return child;
    final h = box.maxHeight - 24;
    final w = math.min(h * 9 / 16, box.maxWidth - 24);
    return Container(
      color: const Color(0xFF06030F),
      child: Center(
        child: ClipRRect(borderRadius: BorderRadius.circular(24), child: SizedBox(width: w, height: h, child: child)),
      ),
    );
  });
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: ReemColors.like, borderRadius: BorderRadius.circular(6)),
        child: const Text('LIVE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: 1)),
      );
}

class _ViewersChip extends StatelessWidget {
  const _ViewersChip(this.count);
  final int count;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(6)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.remove_red_eye_rounded, color: Colors.white, size: 14),
          const SizedBox(width: 4),
          Text('$count', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
        ]),
      );
}

/// Commentaires du direct : ils montent puis s'effacent seuls ; en faisant
/// défiler, on retrouve l'historique (retour au direct après 5 secondes).
class _ChatList extends StatefulWidget {
  const _ChatList(this.messages);
  final List<_ChatMsg> messages;

  @override
  State<_ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<_ChatList> {
  final _seen = Expando<DateTime>();
  bool _history = false;
  DateTime _lastScroll = DateTime.now();
  late final Timer _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
    if (!mounted) return;
    if (_history && DateTime.now().difference(_lastScroll).inSeconds >= 5) _history = false;
    setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _tick.isActive;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.messages;
    final shown = all.length > 100 ? all.sublist(all.length - 100) : all;
    final now = DateTime.now();
    return ShaderMask(
      shaderCallback: (r) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.transparent, Colors.white],
        stops: [0, 0.35],
      ).createShader(r),
      blendMode: BlendMode.dstIn,
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          if (n.dragDetails != null) {
            _lastScroll = DateTime.now();
            if (!_history) setState(() => _history = true);
          }
          return false;
        },
        child: ListView.builder(
          reverse: true,
          padding: EdgeInsets.zero,
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: shown.length,
          itemBuilder: (context, i) {
            final m = shown[shown.length - 1 - i];
            final born = _seen[m] ??= now;
            final visible = _history || now.difference(born).inSeconds < 8;
            return AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: const Duration(milliseconds: 700),
              child: TweenAnimationBuilder<double>(
                key: ObjectKey(m),
                tween: Tween(begin: 1, end: 0),
                duration: const Duration(milliseconds: 350),
                builder: (context, t, child) => Transform.translate(offset: Offset(0, 18 * t), child: child),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2.5),
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '${m.name}  ', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w800)),
                      TextSpan(text: m.text, style: const TextStyle(color: Colors.white)),
                    ]),
                    style: const TextStyle(fontSize: 14, shadows: reemTextShadow),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FloatingHearts extends StatelessWidget {
  const _FloatingHearts(this.hearts);
  final List<_Heart> hearts;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        children: [
          for (final h in hearts)
            Positioned(
              right: 14,
              bottom: 90,
              child: TweenAnimationBuilder<double>(
                key: ValueKey(h.id),
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 1800),
                builder: (context, t, child) => Transform.translate(
                  offset: Offset(math.sin(t * 5 + h.dx) * 18 * h.dx, -t * 260),
                  child: Opacity(opacity: (1 - t).clamp(0.0, 1.0), child: child),
                ),
                child: const Icon(Icons.favorite_rounded, color: ReemColors.like, size: 30),
              ),
            ),
        ],
      ),
    );
  }
}

/// Fond affiché quand la caméra est masquée : photo du présentateur + message.
Widget _cameraOffCover(String? photoPath, String name, String title, String subtitle) {
  final photo = absoluteMediaUrl(photoPath);
  return Container(
    color: const Color(0xFF0B0714),
    alignment: Alignment.center,
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      CircleAvatar(
        radius: 58,
        backgroundColor: ReemColors.surfaceHigh,
        backgroundImage: photo != null ? NetworkImage(photo) : null,
        child: photo == null ? Text(name.isEmpty ? '?' : name[0].toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w800)) : null,
      ),
      const SizedBox(height: 18),
      const Icon(Icons.videocam_off_rounded, color: Colors.white70, size: 28),
      const SizedBox(height: 6),
      Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 13)),
    ]),
  );
}

/// Connexion LiveKit + chat / cœurs partagés par le présentateur et les spectateurs.
mixin _LiveRoomMixin<T extends StatefulWidget> on State<T> {
  // Réglages audio standards (annulation d'écho, réduction du bruit, gain automatique) : ce sont ceux du
  // navigateur / du téléphone, qui marchent partout. Pas d'options expérimentales (elles pouvaient couper le son).
  final Room room = Room(
    roomOptions: const RoomOptions(
      adaptiveStream: true,
      dynacast: true,
      defaultAudioCaptureOptions: AudioCaptureOptions(
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true,
      ),
    ),
  );
  EventsListener<RoomEvent>? events;
  final List<_ChatMsg> messages = [];
  final List<_Heart> hearts = [];
  final List<_GiftFx> giftFx = [];
  int _heartId = 0;
  int _giftId = 0;
  bool connected = false;
  String? error;

  void onExtraEvents(EventsListener<RoomEvent> l) {}

  Future<void> connectRoom(String url, String token) async {
    try {
      events = room.createListener()
        ..on<DataReceivedEvent>(_onData)
        ..on<ParticipantConnectedEvent>((_) => _refresh())
        ..on<ParticipantDisconnectedEvent>((_) => _refresh())
        ..on<TrackSubscribedEvent>((_) => _refresh())
        ..on<TrackUnsubscribedEvent>((_) => _refresh())
        ..on<LocalTrackPublishedEvent>((_) => _refresh())
        ..on<TrackMutedEvent>((_) => _refresh())
        ..on<TrackUnmutedEvent>((_) => _refresh())
        ..on<ActiveSpeakersChangedEvent>((_) => _refresh());
      onExtraEvents(events!);
      await room.connect(url, token);
      connected = true;
      _refresh();
    } catch (e) {
      if (mounted) setState(() => error = 'Connexion impossible : $e');
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _onData(DataReceivedEvent e) {
    try {
      final map = jsonDecode(utf8.decode(e.data)) as Map;
      if (e.topic == 'like') {
        addHeart();
      } else if (e.topic == 'chat') {
        if (!mounted) return;
        setState(() => messages.add(_ChatMsg('${map['n']}', '${map['m']}')));
      } else if (e.topic == 'gift') {
        // Animation seulement : l'argent a déjà été réglé par le serveur chez l'envoyeur
        showGift('${map['e']}', '${map['n']}', '${map['g']}', int.tryParse('${map['q']}') ?? 1);
      }
    } catch (_) {}
  }

  void addHeart() {
    if (!mounted) return;
    final h = _Heart(_heartId++, (math.Random().nextDouble() * 2 - 1));
    setState(() => hearts.add(h));
    Future.delayed(const Duration(milliseconds: 1900), () {
      if (mounted) setState(() => hearts.removeWhere((x) => x.id == h.id));
    });
  }

  void showGift(String emoji, String sender, String name, int qty) {
    if (!mounted) return;
    final g = _GiftFx(_giftId++, emoji, '$sender · $name${qty > 1 ? ' ×$qty' : ''}');
    setState(() => giftFx.add(g));
    Future.delayed(const Duration(milliseconds: 3600), () {
      if (mounted) setState(() => giftFx.removeWhere((x) => x.id == g.id));
    });
  }

  /// Après un envoi réussi : on prévient tout le monde dans la salle
  void announceGift(GiftSent s) {
    showGift(s.emoji, s.sender, s.name, s.quantity);
    sendData('gift', {'e': s.emoji, 'n': s.sender, 'g': s.name, 'q': s.quantity});
  }

  Future<void> sendData(String topic, Map<String, dynamic> payload) async {
    try {
      await room.localParticipant?.publishData(utf8.encode(jsonEncode(payload)), reliable: true, topic: topic);
    } catch (_) {}
  }

  String get myName => (SessionManager().currentUser?['name'] ?? 'Invité').toString();

  void sendChat(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    setState(() => messages.add(_ChatMsg(myName, t)));
    sendData('chat', {'n': myName, 'm': t});
  }

  void sendHeart() {
    HapticFeedback.lightImpact();
    addHeart();
    sendData('like', {'l': 1});
  }

  Future<void> disposeRoom() async {
    try {
      events?.dispose();
      await room.disconnect();
      await room.dispose();
    } catch (_) {}
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Écran du présentateur
// ─────────────────────────────────────────────────────────────────────────────

class LiveHostScreen extends StatefulWidget {
  const LiveHostScreen({super.key, required this.session});
  final LiveSession session;

  @override
  State<LiveHostScreen> createState() => _LiveHostScreenState();
}

class _LiveHostScreenState extends State<LiveHostScreen> with _LiveRoomMixin<LiveHostScreen> {
  Timer? _beat;
  bool _micOn = true;
  bool _camOn = true;
  bool _front = true;
  bool _ending = false;
  DateTime? _startedAt;
  Timer? _tick;
  int _elapsed = 0;

  int get _viewers => room.remoteParticipants.length;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    await connectRoom(widget.session.url, widget.session.token);
    if (error != null || !mounted) return;
    try {
      await room.localParticipant?.setCameraEnabled(true);
      await room.localParticipant?.setMicrophoneEnabled(true);
    } catch (e) {
      if (mounted) setState(() => error = 'Caméra ou micro refusés : $e');
      return;
    }
    _startedAt = DateTime.now();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        duration: Duration(seconds: 5),
        content: Text('Astuce : mets des écouteurs, et ne reste pas près d’un autre appareil connecté au live (écho).'),
      ));
    }
    LiveService().heartbeat(widget.session.live.id, 0);
    _beat = Timer.periodic(const Duration(seconds: 20), (_) => LiveService().heartbeat(widget.session.live.id, _viewers));
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsed = DateTime.now().difference(_startedAt!).inSeconds);
    });
  }

  VideoTrack? get _localVideo {
    for (final p in room.localParticipant?.videoTrackPublications ?? <LocalTrackPublication<LocalVideoTrack>>[]) {
      final t = p.track;
      if (t != null && !p.muted) return t;
    }
    return null;
  }

  /// Masquer / afficher la caméra pendant le live : le son continue, les spectateurs voient ta photo.
  bool _camBusy = false;
  Future<void> _toggleCamera() async {
    if (_camBusy) return;
    _camBusy = true;
    final next = !_camOn;
    try {
      await room.localParticipant?.setCameraEnabled(next);
      _camOn = next;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Impossible de changer la caméra : $e')));
      }
    }
    _camBusy = false;
    if (mounted) setState(() {});
  }

  Future<void> _flip() async {
    if (!_camOn) return;
    for (final p in room.localParticipant?.videoTrackPublications ?? <LocalTrackPublication<LocalVideoTrack>>[]) {
      final t = p.track;
      if (t != null) {
        _front = !_front;
        try {
          await t.setCameraPosition(_front ? CameraPosition.front : CameraPosition.back);
        } catch (_) {}
        if (mounted) setState(() {});
        return;
      }
    }
  }

  Future<void> _confirmEnd() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ReemColors.surface,
        title: const Text('Terminer le live ?'),
        content: Text('Tu as été en direct ${_clock(_elapsed)} avec jusqu’à ${math.max(_viewers, widget.session.live.peakViewers)} spectateur(s).'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Continuer')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Terminer', style: TextStyle(color: ReemColors.like))),
        ],
      ),
    );
    if (ok != true) return;
    _ending = true;
    _beat?.cancel();
    _tick?.cancel();
    await LiveService().end(widget.session.live.id);
    await disposeRoom();
    if (mounted) Navigator.pop(context);
  }

  String _clock(int s) {
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final r = (s % 60).toString().padLeft(2, '0');
    return '$m:$r';
  }

  @override
  void dispose() {
    _beat?.cancel();
    _tick?.cancel();
    if (!_ending) LiveService().end(widget.session.live.id);
    disposeRoom();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = _localVideo;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmEnd();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _liveFrame(
          Stack(
            fit: StackFit.expand,
            children: [
              if (video != null && _camOn)
                VideoTrackRenderer(video, fit: VideoViewFit.cover, mirrorMode: _front ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off)
              else if (!_camOn)
                _cameraOffCover(widget.session.live.userPhoto, widget.session.live.userName, 'Caméra masquée', 'Les spectateurs t’entendent toujours.')
              else
                const ColoredBox(color: Color(0xFF111111)),
              const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x99000000), Color(0x00000000), Color(0x00000000), Color(0xAA000000)],
                      stops: [0, 0.2, 0.65, 1],
                    ),
                  ),
                ),
              ),
              if (error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
                  ),
                )
              else if (!connected || video == null && _camOn)
                const Center(child: CircularProgressIndicator(color: ReemColors.primary)),
              SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: Row(
                        children: [
                          const _LiveBadge(),
                          const SizedBox(width: 8),
                          _ViewersChip(_viewers),
                          const SizedBox(width: 8),
                          Text(_clock(_elapsed), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, shadows: reemTextShadow)),
                          const Spacer(),
                          GestureDetector(
                            onTap: _confirmEnd,
                            child: const Icon(Icons.close_rounded, color: Colors.white, size: 30, shadows: reemTextShadow),
                          ),
                        ],
                      ),
                    ),
                    if (widget.session.live.title.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(widget.session.live.title,
                              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800, shadows: reemTextShadow)),
                        ),
                      ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 70, 6),
                      child: SizedBox(height: MediaQuery.sizeOf(context).height * .42, child: _ChatList(messages)),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        !_micOn
                            ? 'Micro coupé'
                            : (room.localParticipant?.isSpeaking == true ? '● Ta voix est bien captée' : 'Parle : ce voyant s’allume si le micro fonctionne'),
                        style: TextStyle(
                          color: !_micOn ? ReemColors.like : (room.localParticipant?.isSpeaking == true ? const Color(0xFF3DDC84) : Colors.white70),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          shadows: reemTextShadow,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _ctl(_micOn ? Icons.mic_rounded : Icons.mic_off_rounded, _micOn ? 'Micro' : 'Muet', () async {
                            _micOn = !_micOn;
                            await room.localParticipant?.setMicrophoneEnabled(_micOn);
                            if (mounted) setState(() {});
                          }, off: !_micOn),
                          const SizedBox(width: 18),
                          _ctl(Icons.cameraswitch_rounded, 'Retourner', _flip),
                          const SizedBox(width: 18),
                          _ctl(_camOn ? Icons.videocam_rounded : Icons.videocam_off_rounded, _camOn ? 'Masquer' : 'Afficher', _toggleCamera, off: !_camOn),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              _FloatingHearts(hearts),
            _GiftOverlay(giftFx),
            ],
          ),
        ),
      ),
    );
  }

  Widget _ctl(IconData icon, String label, VoidCallback onTap, {bool off = false}) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(shape: BoxShape.circle, color: off ? ReemColors.like : Colors.black45),
            child: Icon(icon, color: Colors.white, size: 26),
          ),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, shadows: reemTextShadow)),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Écran du spectateur
// ─────────────────────────────────────────────────────────────────────────────

class LiveViewerScreen extends StatefulWidget {
  const LiveViewerScreen({super.key, required this.live});
  final LiveInfo live;

  @override
  State<LiveViewerScreen> createState() => _LiveViewerScreenState();
}

class _LiveViewerScreenState extends State<LiveViewerScreen> with _LiveRoomMixin<LiveViewerScreen> {
  final TextEditingController _input = TextEditingController();
  bool _hostLeft = false;
  bool _joining = true;
  bool _soundOn = true;
  bool _needAudioTap = kIsWeb;

  Future<void> _enableAudio() async {
    try {
      await room.startAudio();
    } catch (_) {}
    if (mounted) setState(() => _needAudioTap = false);
  }

  @override
  void onExtraEvents(EventsListener<RoomEvent> l) {
    l.on<ParticipantDisconnectedEvent>((e) {
      if (e.participant.identity == widget.live.hostIdentity && mounted) setState(() => _hostLeft = true);
    });
  }

  @override
  void initState() {
    super.initState();
    _join();
  }

  Future<void> _join() async {
    try {
      final s = await LiveService().join(widget.live.id);
      await connectRoom(s.url, s.token);
      // Navigateur : le son ne démarre qu'après un toucher (on essaie, sinon le bouton « Activer le son » s'affiche)
      try {
        await room.startAudio();
      } catch (_) {}
    } on LiveException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
    if (mounted) setState(() => _joining = false);
  }

  /// Le présentateur a masqué sa caméra (sa piste vidéo existe mais est en pause).
  bool get _hostCameraOff {
    for (final p in room.remoteParticipants.values) {
      final pubs = p.videoTrackPublications.toList();
      if (pubs.isNotEmpty && pubs.every((x) => x.muted)) return true;
    }
    return false;
  }

  Future<void> _toggleSound() async {
    _soundOn = !_soundOn;
    for (final p in room.remoteParticipants.values) {
      for (final pub in p.audioTrackPublications) {
        try {
          if (_soundOn) {
            await pub.track?.enable();
          } else {
            await pub.track?.disable();
          }
        } catch (_) {}
      }
    }
    if (mounted) setState(() {});
  }

  VideoTrack? get _hostVideo {
    VideoTrack? fallback;
    for (final p in room.remoteParticipants.values) {
      for (final pub in p.videoTrackPublications) {
        final t = pub.track;
        if (t == null || pub.muted) continue;
        if (p.identity == widget.live.hostIdentity) return t;
        fallback ??= t;
      }
    }
    return fallback;
  }

  @override
  void dispose() {
    _input.dispose();
    disposeRoom();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.live;
    final video = _hostVideo;
    final photo = absoluteMediaUrl(live.userPhoto);
    final ended = _hostLeft;
    return Scaffold(
      backgroundColor: Colors.black,
      body: _liveFrame(
        Stack(
          fit: StackFit.expand,
          children: [
            if (video != null && !ended)
              VideoTrackRenderer(video, fit: VideoViewFit.cover)
            else if (_hostCameraOff && !ended)
              _cameraOffCover(live.userPhoto, live.userName, 'Caméra masquée', 'Tu entends toujours le présentateur.')
            else
              const ColoredBox(color: Color(0xFF0B0714)),
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x99000000), Color(0x00000000), Color(0x00000000), Color(0xAA000000)],
                    stops: [0, 0.2, 0.65, 1],
                  ),
                ),
              ),
            ),
            if (error != null)
              _centerMessage(Icons.sensors_off_rounded, error!)
            else if (ended)
              _centerMessage(Icons.sensors_off_rounded, 'Le live est terminé.')
            else if (_joining || (connected && video == null && !_hostCameraOff))
              Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(color: ReemColors.primary),
                  const SizedBox(height: 14),
                  Text(_joining ? 'Connexion au live…' : 'En attente de l’image…', style: const TextStyle(color: Colors.white70)),
                ]),
              ),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 19,
                          backgroundColor: ReemColors.surfaceHigh,
                          backgroundImage: photo != null ? NetworkImage(photo) : null,
                          child: photo == null ? Text(live.userName.isEmpty ? '?' : live.userName[0].toUpperCase(), style: const TextStyle(color: Colors.white)) : null,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(live.userName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, shadows: reemTextShadow)),
                              if (live.title.isNotEmpty)
                                Text(live.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12, shadows: reemTextShadow)),
                            ],
                          ),
                        ),
                        const _LiveBadge(),
                        const SizedBox(width: 6),
                        _ViewersChip(room.remoteParticipants.length),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: _toggleSound,
                          child: Icon(_soundOn ? Icons.volume_up_rounded : Icons.volume_off_rounded, color: Colors.white, size: 26, shadows: reemTextShadow),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => Navigator.pop(context),
                          child: const Icon(Icons.close_rounded, color: Colors.white, size: 30, shadows: reemTextShadow),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 70, 6),
                    child: SizedBox(height: MediaQuery.sizeOf(context).height * .42, child: _ChatList(messages)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _input,
                            enabled: connected && !ended,
                            style: const TextStyle(color: Colors.white),
                            textInputAction: TextInputAction.send,
                            onSubmitted: (v) {
                              sendChat(v);
                              _input.clear();
                            },
                            decoration: InputDecoration(
                              hintText: 'Dis quelque chose…',
                              hintStyle: const TextStyle(color: Colors.white60),
                              filled: true,
                              fillColor: Colors.black45,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: connected && !ended
                              ? () {
                                  sendChat(_input.text);
                                  _input.clear();
                                }
                              : null,
                          child: const CircleAvatar(radius: 22, backgroundColor: Colors.black45, child: Icon(Icons.send_rounded, color: Colors.white, size: 21)),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: connected && !ended
                              ? () => showGiftSheet(context, targetType: 'live', targetId: widget.live.id, onSent: announceGift)
                              : null,
                          child: const CircleAvatar(radius: 22, backgroundColor: Color(0xFFFFB020), child: Icon(Icons.card_giftcard_rounded, color: Colors.white, size: 23)),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: connected && !ended ? sendHeart : null,
                          child: const CircleAvatar(radius: 22, backgroundColor: ReemColors.like, child: Icon(Icons.favorite_rounded, color: Colors.white, size: 24)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            _FloatingHearts(hearts),
            _GiftOverlay(giftFx),
            if (_needAudioTap && error == null && !ended)
              Align(
                alignment: const Alignment(0, -0.35),
                child: GestureDetector(
                  onTap: _enableAudio,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                    decoration: BoxDecoration(color: ReemColors.primary, borderRadius: BorderRadius.circular(30)),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.volume_up_rounded, color: Colors.white),
                      SizedBox(width: 8),
                      Text('Touche pour activer le son', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                    ]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _centerMessage(IconData icon, String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: Colors.white70, size: 54),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
          ]),
        ),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Liste des lives en cours
// ─────────────────────────────────────────────────────────────────────────────

class LiveListView extends StatefulWidget {
  const LiveListView({super.key, this.padding = const EdgeInsets.all(12), this.columns = 2});
  final EdgeInsets padding;
  final int columns;

  @override
  State<LiveListView> createState() => _LiveListViewState();
}

class _LiveListViewState extends State<LiveListView> {
  List<LiveInfo> _lives = [];
  bool _loading = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load(silent: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    final l = await LiveService().fetchLives();
    if (!mounted) return;
    setState(() {
      _lives = l;
      _loading = false;
    });
    LiveRegistry.byUser.value = {for (final x in l) x.userId: x};
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(widget.padding.left, 6, widget.padding.right, 10),
          child: GestureDetector(
            onTap: () => goLiveFlow(context).then((_) => _load(silent: true)),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              decoration: BoxDecoration(
                gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2A1166), Color(0xFF8F55FF), Color(0xFFFF8A2B)]),
                borderRadius: BorderRadius.circular(22),
                boxShadow: [BoxShadow(color: const Color(0xFF8F55FF).withOpacity(0.35), blurRadius: 18, offset: const Offset(0, 6))],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Lance ton live', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900)),
                        const SizedBox(height: 3),
                        Text(
                          _lives.isEmpty ? 'Sois le premier à passer en direct !' : '${_lives.length} live${_lives.length > 1 ? 's' : ''} en cours maintenant',
                          style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22)),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.sensors_rounded, color: Color(0xFFFF3B5C), size: 18),
                      SizedBox(width: 6),
                      Text('Go live', style: TextStyle(color: Color(0xFF0B0714), fontWeight: FontWeight.w900, fontSize: 13.5)),
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_lives.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(widget.padding.left + 4, 0, widget.padding.right, 2),
            child: Row(children: [
              Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFFFF3B5C), shape: BoxShape.circle)),
              const SizedBox(width: 8),
              const Text('En direct maintenant', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            ]),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: _loading && _lives.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _lives.isEmpty
                    ? ListView(children: [
                        const SizedBox(height: 70),
                        Center(
                          child: Container(
                            width: 96,
                            height: 96,
                            decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF8F55FF).withOpacity(0.15)),
                            child: const Icon(Icons.sensors_off_rounded, size: 46, color: Color(0xFF8F55FF)),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Center(child: Text('Personne n’est en direct', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
                        const SizedBox(height: 6),
                        const Center(child: Text('Reviens dans un instant, ou lance le tien !', style: TextStyle(color: ReemColors.textMuted))),
                      ])
                    : GridView.builder(
                        padding: widget.padding,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: widget.columns,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.72,
                        ),
                        itemCount: _lives.length,
                        itemBuilder: (context, i) => _LiveCard(live: _lives[i], onTap: () => openLive(context, _lives[i]).then((_) => _load(silent: true))),
                      ),
          ),
        ),
      ],
    );
  }
}

class _LiveCard extends StatelessWidget {
  const _LiveCard({required this.live, required this.onTap});
  final LiveInfo live;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final photo = absoluteMediaUrl(live.userPhoto);
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2A1166), Color(0xFF8F55FF), Color(0xFFFF8A2B)]),
              ),
            ),
            if (photo != null) Opacity(opacity: 0.55, child: Image.network(photo, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox())),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0xCC000000)], stops: [0.4, 1]),
              ),
            ),
            const Positioned(left: 10, top: 10, child: _LiveBadge()),
            Positioned(right: 10, top: 10, child: _ViewersChip(live.viewerCount)),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(shape: BoxShape.circle, gradient: ReemColors.gradient),
                    child: CircleAvatar(
                      radius: 17,
                      backgroundColor: const Color(0xFF221838),
                      backgroundImage: photo != null ? NetworkImage(photo) : null,
                      child: photo == null ? const Icon(Icons.person_rounded, color: Colors.white54, size: 18) : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (live.title.isNotEmpty)
                          Text(live.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13.5, shadows: reemTextShadow)),
                        Text(live.userName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12, shadows: reemTextShadow)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LiveListScreen extends StatelessWidget {
  const LiveListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Lives en cours')),
      body: const LiveListView(),
    );
  }
}
