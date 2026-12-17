import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/auth_service.dart';
import '../services/live_service.dart';
import '../services/reem_filters.dart';
import '../widgets/filter_thumb.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';
import 'auth_screen.dart';
import 'live_screens.dart';
import 'mini_dramas_screen.dart';
import 'upload_screen.dart';

Map<String, String> _h() => {
  'Accept': 'application/json',
  'Content-Type': 'application/json',
  if (SessionManager().authToken != null)
    'Authorization': 'Bearer ${SessionManager().authToken}',
};

Uri _u(String p) => Uri.parse('${AuthService.baseUrl}$p');

Future<dynamic> _getJson(String path) async {
  try {
    final r = await http
        .get(_u(path), headers: _h())
        .timeout(const Duration(seconds: 25));
    if (r.statusCode == 200) return jsonDecode(r.body);
  } catch (_) {}
  return null;
}

String _n(dynamic v) {
  final n = int.tryParse('$v') ?? 0;
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)} M';
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)} k';
  return '$n';
}

Widget _needLogin(BuildContext context, String what) => Center(
  child: Padding(
    padding: const EdgeInsets.all(28),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          Icons.lock_outline_rounded,
          size: 48,
          color: ReemColors.textMuted,
        ),
        const SizedBox(height: 12),
        Text('Connecte-toi pour $what.', textAlign: TextAlign.center),
        const SizedBox(height: 14),
        ElevatedButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AuthScreen()),
          ),
          child: const Text('Se connecter'),
        ),
      ],
    ),
  ),
);

Widget _body(Widget child) => Align(
  alignment: Alignment.topCenter,
  child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 720),
    child: child,
  ),
);

// ─────────────────────────────────────────────────────────────────────────────
// REEM STUDIO : tableau de bord du créateur
// ─────────────────────────────────────────────────────────────────────────────

class StudioScreen extends StatefulWidget {
  const StudioScreen({super.key});

  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends State<StudioScreen> {
  Map<String, dynamic>? _data;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (SessionManager().isAuthenticated) {
      final d = await _getJson('/studio/overview');
      if (d is Map) _data = Map<String, dynamic>.from(d);
    }
    if (mounted) setState(() => _loading = false);
  }

  Widget _stat(
    IconData icon,
    String label,
    dynamic value, [
    Color color = ReemColors.primary,
  ]) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: context.reem.surface,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: context.reem.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(icon, color: color, size: 21),
            ),
            const Spacer(),
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ],
        ),
        const Spacer(),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            _n(value),
            style: TextStyle(
              color: context.reem.text,
              fontSize: 30,
              height: 1,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.8,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: context.reem.textMuted,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  Widget _action(
    IconData icon,
    String label,
    String sub,
    List<Color> colors,
    double width,
    VoidCallback onTap,
  ) => Material(
    color: context.reem.surface,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: width,
        constraints: const BoxConstraints(minHeight: 92),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: context.reem.border),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: colors.first.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: colors.first, size: 22),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    label,
                    maxLines: 2,
                    style: TextStyle(
                      color: context.reem.text,
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    sub,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.reem.textMuted,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = _data?['totals'] is Map
        ? Map<String, dynamic>.from(_data!['totals'] as Map)
        : <String, dynamic>{};
    final name = '${SessionManager().currentUser?['name'] ?? ''}'
        .split(' ')
        .first;
    return Scaffold(
      appBar: AppBar(title: const Text('Reem Studio')),
      body: !SessionManager().isAuthenticated
          ? _needLogin(context, 'voir ton Studio')
          : _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _body(
                ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: context.isDarkMode
                              ? const [
                                  Color(0xFF2A1166),
                                  Color(0xFF7042D9),
                                  Color(0xFF9B62F4),
                                ]
                              : const [
                                  Color(0xFFF0E8FF),
                                  Color(0xFFE4D8FF),
                                  Color(0xFFFAF7FF),
                                ],
                        ),
                        borderRadius: BorderRadius.circular(26),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name.isEmpty
                                      ? 'Bienvenue au Studio'
                                      : 'Salut $name 👋',
                                  style: TextStyle(
                                    color: context.isDarkMode ? Colors.white : context.reem.text,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${_n(t['views'])} vues · ${_n(t['followers'])} abonnés',
                                  style: TextStyle(
                                    color: context.isDarkMode
                                        ? Colors.white70
                                        : context.reem.textSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.auto_awesome_rounded,
                            color: Color(0xFFFFC83D),
                            size: 34,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = constraints.maxWidth >= 560 ? 2 : 1;
                        final cardWidth = (constraints.maxWidth - (columns - 1) * 10) / columns;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                        _action(
                          Icons.video_call_rounded,
                          'Publier',
                          'Une nouvelle vidéo',
                          const [Color(0xFF8F55FF), Color(0xFF5B2BD9)],
                          cardWidth,
                          () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const UploadScreen(),
                            ),
                          ).then((_) => _load()),
                        ),
                        _action(
                          Icons.sensors_rounded,
                          'Passer en direct',
                          'Parle à ta communauté',
                          const [Color(0xFFFF3B5C), Color(0xFFFF8A2B)],
                          cardWidth,
                          () => goLiveFlow(context),
                        ),
                        _action(
                          Icons.movie_filter_rounded,
                          'Mini-dramas',
                          'Tes séries',
                          const [Color(0xFFFF8A2B), Color(0xFFFFC83D)],
                          cardWidth,
                          () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const MiniDramasScreen(),
                            ),
                          ),
                        ),
                        _action(
                          Icons.trending_up_rounded,
                          'Promouvoir',
                          'Plus de vues',
                          const [Color(0xFF16A394), Color(0xFF8F55FF)],
                          cardWidth,
                          () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const PromoteScreen(),
                            ),
                          ),
                        ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 22),
                    const Text(
                      'Vue d’ensemble',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 10),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final stats = <(IconData, String, dynamic, Color)>[
                          (
                            Icons.play_circle_outline_rounded,
                            'Vidéos',
                            t['videos'],
                            ReemColors.primary,
                          ),
                          (
                            Icons.remove_red_eye_outlined,
                            'Vues',
                            t['views'],
                            const Color(0xFF3BA7FF),
                          ),
                          (
                            Icons.favorite_border_rounded,
                            'J’aime',
                            t['likes'],
                            ReemColors.like,
                          ),
                          (
                            Icons.chat_bubble_outline_rounded,
                            'Commentaires',
                            t['comments'],
                            ReemColors.accent,
                          ),
                          (
                            Icons.repeat_rounded,
                            'Partages',
                            t['reposts'],
                            const Color(0xFF16A394),
                          ),
                          (
                            Icons.people_outline_rounded,
                            'Abonnés',
                            t['followers'],
                            ReemColors.primary,
                          ),
                          (
                            Icons.person_add_alt_outlined,
                            'Abonnements',
                            t['following'],
                            const Color(0xFF3BA7FF),
                          ),
                          (
                            Icons.sensors_rounded,
                            'Lives',
                            t['lives'],
                            ReemColors.like,
                          ),
                          (
                            Icons.movie_filter_outlined,
                            'Séries',
                            t['series'],
                            ReemColors.gold,
                          ),
                        ];
                        final columns = constraints.maxWidth >= 620 ? 3 : 2;
                        return GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: stats.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                                childAspectRatio: columns == 3 ? 1.25 : 1.35,
                              ),
                          itemBuilder: (context, index) {
                            final stat = stats[index];
                            return _stat(stat.$1, stat.$2, stat.$3, stat.$4);
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 18),
                    _StudioCharts(
                      series: _data?['series'] is Map
                          ? Map<String, dynamic>.from(_data!['series'] as Map)
                          : const {},
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// OUTILS LIVE
// ─────────────────────────────────────────────────────────────────────────────

class LiveToolsScreen extends StatefulWidget {
  const LiveToolsScreen({super.key});

  @override
  State<LiveToolsScreen> createState() => _LiveToolsScreenState();
}

class _LiveToolsScreenState extends State<LiveToolsScreen> {
  List<LiveInfo> _history = [];
  final _title = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!SessionManager().isAuthenticated) return;
    final h = await LiveService().mine();
    if (mounted) setState(() => _history = h);
  }

  String _dur(LiveInfo l) {
    if (l.startedAt == null || l.endedAt == null) return '—';
    final s = l.endedAt!.difference(l.startedAt!).inSeconds;
    return s >= 3600
        ? '${s ~/ 3600} h ${(s % 3600) ~/ 60} min'
        : '${s ~/ 60} min';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Outils LIVE')),
      body: !SessionManager().isAuthenticated
          ? _needLogin(context, 'passer en direct')
          : _body(
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: ReemColors.gradient,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Passer en direct',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _title,
                          maxLength: 120,
                          style: const TextStyle(color: Colors.white),
                          decoration: const InputDecoration(
                            hintText: 'Titre du live (facultatif)',
                            hintStyle: TextStyle(color: Colors.white70),
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.black,
                            ),
                            onPressed: () => goLiveFlow(
                              context,
                              title: _title.text.trim(),
                            ).then((_) => _load()),
                            icon: const Icon(Icons.sensors_rounded),
                            label: const Text('Démarrer le live'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const LiveListScreen()),
                    ),
                    icon: const Icon(Icons.live_tv_rounded),
                    label: const Text('Voir les lives en cours'),
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Mes lives',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  if (_history.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        'Tu n’as pas encore fait de live.',
                        style: TextStyle(color: ReemColors.textMuted),
                      ),
                    ),
                  for (final l in _history)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: l.status == 'live'
                            ? ReemColors.like
                            : context.reem.surfaceHigh,
                        child: const Icon(
                          Icons.sensors_rounded,
                          color: Colors.white,
                        ),
                      ),
                      title: Text(
                        l.title.isEmpty ? 'Live sans titre' : l.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${l.startedAt != null ? '${l.startedAt!.toLocal()}'.substring(0, 16) : ''} · ${_dur(l)} · pic ${l.peakViewers} spectateur(s)',
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PROMOUVOIR UNE PUBLICATION (demande envoyée à l'équipe REEM)
// ─────────────────────────────────────────────────────────────────────────────

class PromoteScreen extends StatefulWidget {
  const PromoteScreen({super.key});

  @override
  State<PromoteScreen> createState() => _PromoteScreenState();
}

class _PromoteScreenState extends State<PromoteScreen> {
  List<Map<String, dynamic>> _videos = [];
  List<Map<String, dynamic>> _requests = [];
  int? _videoId;
  int _budget = 2500;
  int _days = 3;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!SessionManager().isAuthenticated) return;
    final o = await _getJson('/studio/overview');
    final p = await _getJson('/promotions');
    if (!mounted) return;
    setState(() {
      if (o is Map)
        _videos = [
          for (final v in (o['videos'] as List? ?? []))
            if (v is Map) Map<String, dynamic>.from(v),
        ];
      if (p is List)
        _requests = [
          for (final r in p)
            if (r is Map) Map<String, dynamic>.from(r),
        ];
      _videoId ??= _videos.isNotEmpty
          ? int.tryParse('${_videos.first['id']}')
          : null;
    });
  }

  Future<void> _send() async {
    if (_videoId == null) return;
    setState(() => _busy = true);
    try {
      final r = await http.post(
        _u('/promotions'),
        headers: _h(),
        body: jsonEncode({
          'video_id': _videoId,
          'budget': _budget,
          'days': _days,
        }),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            r.statusCode == 201
                ? 'Demande envoyée. L’équipe REEM te contactera.'
                : 'Envoi impossible.',
          ),
        ),
      );
      if (r.statusCode == 201) _load();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Envoi impossible.')));
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _chips<T>(
    List<T> values,
    T current,
    String Function(T) label,
    ValueChanged<T> on,
  ) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final v in values)
        ChoiceChip(
          label: Text(label(v)),
          selected: v == current,
          onSelected: (_) => on(v),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Promouvoir la publication')),
      body: !SessionManager().isAuthenticated
          ? _needLogin(context, 'promouvoir une vidéo')
          : _body(
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text(
                    'Choisis la vidéo à mettre en avant, ton budget et la durée. L’équipe REEM valide ta demande et te contacte pour le paiement.',
                    style: TextStyle(color: ReemColors.textMuted, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  if (_videos.isEmpty)
                    const Text('Publie d’abord une vidéo.')
                  else
                    DropdownButtonFormField<int>(
                      value: _videoId,
                      decoration: const InputDecoration(labelText: 'Vidéo'),
                      items: [
                        for (final v in _videos)
                          DropdownMenuItem(
                            value: int.tryParse('${v['id']}'),
                            child: Text(
                              '${v['title']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => _videoId = v),
                    ),
                  const SizedBox(height: 16),
                  const Text(
                    'Budget',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  _chips<int>(
                    const [1000, 2500, 5000, 10000, 25000],
                    _budget,
                    (v) => '$v F',
                    (v) => setState(() => _budget = v),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Durée',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  _chips<int>(
                    const [1, 3, 7, 14],
                    _days,
                    (v) => '$v jour(s)',
                    (v) => setState(() => _days = v),
                  ),
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: _busy || _videoId == null ? null : _send,
                    child: const Text('Envoyer la demande'),
                  ),
                  if (_requests.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const Text(
                      'Mes demandes',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    for (final r in _requests)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.trending_up_rounded),
                        title: Text('${r['budget']} F · ${r['days']} jour(s)'),
                        subtitle: Text(switch ('${r['status']}') {
                          'approved' => 'Acceptée',
                          'rejected' => 'Refusée',
                          _ => 'En attente',
                        }),
                      ),
                  ],
                ],
              ),
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// MES POINTS REEM (« pièces »)
// ─────────────────────────────────────────────────────────────────────────────

class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  Map<String, dynamic>? _bal;
  List<Map<String, dynamic>> _tx = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!SessionManager().isAuthenticated) return;
    final b = await _getJson('/user/points/balance');
    final h = await _getJson('/user/points/history');
    if (!mounted) return;
    setState(() {
      if (b is Map) _bal = Map<String, dynamic>.from(b);
      final list = h is Map ? h['data'] : h;
      if (list is List)
        _tx = [
          for (final e in list)
            if (e is Map) Map<String, dynamic>.from(e),
        ];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mes pièces (points REEM)')),
      body: !SessionManager().isAuthenticated
          ? _needLogin(context, 'voir tes points')
          : _body(
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: ReemColors.gradient,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.toll_rounded,
                          color: Colors.white,
                          size: 40,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${_bal?['points'] ?? 0}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 40,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          '${_bal?['level'] ?? ''}',
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Tu gagnes des points en publiant des vidéos (+10), quand on aime tes vidéos (+2) et en invitant des amis (+50).',
                    style: TextStyle(color: ReemColors.textMuted, height: 1.4),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Historique',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  if (_tx.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        'Aucun mouvement.',
                        style: TextStyle(color: ReemColors.textMuted),
                      ),
                    ),
                  for (final t in _tx)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${t['description'] ?? ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        '+${t['points_amount'] ?? 0}',
                        style: const TextStyle(
                          color: ReemColors.gold,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// EFFETS REEM : tous les filtres ; « Essayer » ouvre la caméra avec le filtre
// ─────────────────────────────────────────────────────────────────────────────

class EffectsScreen extends StatelessWidget {
  const EffectsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final all = ReemFilters.all;
    return Scaffold(
      appBar: AppBar(title: const Text('Effets REEM')),
      body: GridView.builder(
        padding: const EdgeInsets.all(14),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 150,
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          childAspectRatio: 0.82,
        ),
        itemCount: all.length,
        itemBuilder: (context, i) {
          final f = all[i];
          return GestureDetector(
            onTap: () {
              if (!SessionManager().isAuthenticated) {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AuthScreen()),
                );
                return;
              }
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => UploadScreen(initialFilter: i),
                ),
              );
            },
            child: Column(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: LayoutBuilder(
                      builder: (context, c) => SizedBox.expand(
                        child: FittedBox(
                          fit: BoxFit.cover,
                          child: FilterThumb(filter: f, index: i, size: 110),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  f.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                const Text(
                  'Essayer',
                  style: TextStyle(
                    color: ReemColors.primary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CENTRE D'AIDE
// ─────────────────────────────────────────────────────────────────────────────

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  static const _faq = <(String, String)>[
    (
      'Comment publier une vidéo ?',
      'Touche « Importer » (ou le + sur mobile), filme ou choisis une vidéo dans la galerie, ajoute un son ou un filtre, puis publie.',
    ),
    (
      'Quelle différence entre Amis et Suivis ?',
      'Amis : les personnes que tu suis et qui te suivent aussi. Suivis : les personnes que tu suis et qui ne te suivent pas (encore).',
    ),
    (
      'Comment passer en direct ?',
      'Dans la caméra, touche l’onglet LIVE, ou ouvre Plus › Outils LIVE. Les spectateurs te trouvent dans LIVE et voient un anneau rouge autour de ton profil.',
    ),
    (
      'Comment publier un mini-drama ?',
      'Ouvre Mini-dramas › Créer une série. Ajoute tes épisodes (2 minutes maximum chacun) puis publie la saison : tous les épisodes sortent en même temps.',
    ),
    (
      'Comment utiliser un son de la bibliothèque ?',
      'Dans la caméra touche « Ajouter un son », choisis un titre REEM MUSIC, coupe-le à la bonne partie et enregistre.',
    ),
    (
      'Mon compte ou mes vidéos posent problème',
      'Utilise le bouton « Signaler » sur la vidéo concernée, ou modifie ton profil dans Plus › Réglages généraux.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Centre d’aide')),
      body: _body(
        ListView(
          padding: const EdgeInsets.all(12),
          children: [
            for (final q in _faq)
              Card(
                color: context.reem.surface,
                child: ExpansionTile(
                  shape: const Border(),
                  title: Text(
                    q.$1,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  expandedAlignment: Alignment.centerLeft,
                  children: [
                    Text(
                      q.$2,
                      style: TextStyle(
                        color: context.reem.textSecondary,
                        height: 1.4,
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

// Courbes de la « Vue d'ensemble » : une métrique à la fois, sur 7 ou 28 jours.
class _StudioCharts extends StatefulWidget {
  const _StudioCharts({required this.series});
  final Map<String, dynamic> series;

  @override
  State<_StudioCharts> createState() => _StudioChartsState();
}

class _StudioChartsState extends State<_StudioCharts> {
  static const _metrics = <(String, String, Color)>[
    ('views', 'Vues', Color(0xFF8F55FF)),
    ('likes', 'J’aime', Color(0xFFFF4D6D)),
    ('comments', 'Commentaires', Color(0xFFFF8A2B)),
    ('followers', 'Abonnés', Color(0xFF2AA876)),
  ];
  String _key = 'views';
  int _days = 28;

  List<double> _values(String key) {
    final raw = widget.series[key];
    final all = raw is List
        ? [
            for (final v in raw)
              (v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0),
          ]
        : <double>[];
    if (all.length <= _days) return all;
    return all.sublist(all.length - _days);
  }

  @override
  Widget build(BuildContext context) {
    final m = _metrics.firstWhere((e) => e.$1 == _key);
    final values = _values(_key);
    final total = values.fold<double>(0, (a, b) => a + b);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.reem.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.reem.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final e in _metrics)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(e.$2),
                      selected: _key == e.$1,
                      selectedColor: e.$3.withOpacity(0.28),
                      onSelected: (_) => setState(() => _key = e.$1),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                _n(total.round()),
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  color: m.$3,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${m.$2.toLowerCase()} sur $_days jours',
                style: const TextStyle(
                  color: ReemColors.textMuted,
                  fontSize: 12.5,
                ),
              ),
              const Spacer(),
              for (final d in const [7, 28])
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: GestureDetector(
                    onTap: () => setState(() => _days = d),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: _days == d ? m.$3 : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: m.$3),
                      ),
                      child: Text(
                        '${d}j',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _days == d ? Colors.white : m.$3,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 170,
            width: double.infinity,
            child: values.length < 2
                ? const Center(
                    child: Text(
                      'Pas encore assez de données.',
                      style: TextStyle(color: ReemColors.textMuted),
                    ),
                  )
                : CustomPaint(
                    painter: _LinePainter(values, m.$3, ReemColors.textMuted),
                  ),
          ),
        ],
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.values, this.color, this.muted);
  final List<double> values;
  final Color color;
  final Color muted;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 34.0, bottom = 20.0, top = 8.0;
    final w = size.width - left, h = size.height - bottom - top;
    var maxV = values.fold<double>(0, (a, b) => b > a ? b : a);
    if (maxV < 4) maxV = 4;
    final grid = Paint()
      ..color = muted.withOpacity(0.18)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = top + h * i / 4;
      canvas.drawLine(Offset(left, y), Offset(size.width, y), grid);
      final tp = TextPainter(
        text: TextSpan(
          text: _short(maxV * (4 - i) / 4),
          style: TextStyle(color: muted, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(left - tp.width - 6, y - tp.height / 2));
    }
    final pts = <Offset>[
      for (var i = 0; i < values.length; i++)
        Offset(
          left + w * i / (values.length - 1),
          top + h * (1 - values[i] / maxV),
        ),
    ];
    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final p0 = pts[i - 1], p1 = pts[i];
      final cx = (p0.dx + p1.dx) / 2;
      line.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }
    final area = Path.from(line)
      ..lineTo(pts.last.dx, top + h)
      ..lineTo(pts.first.dx, top + h)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withOpacity(0.35), color.withOpacity(0)],
        ).createShader(Rect.fromLTWH(left, top, w, h)),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(pts.last, 4.5, Paint()..color = color);
    // Dates : début, milieu, fin
    final labels = {
      0: 'il y a ${values.length - 1} j',
      values.length ~/ 2: 'il y a ${values.length - 1 - values.length ~/ 2} j',
      values.length - 1: 'auj.',
    };
    labels.forEach((i, text) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(color: muted, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final x = (pts[i].dx - tp.width / 2).clamp(
        left - 10,
        size.width - tp.width,
      );
      tp.paint(canvas, Offset(x, size.height - tp.height));
    });
  }

  static String _short(double v) {
    if (v >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}M';
    if (v >= 1000) return '${(v / 1000).toStringAsFixed(1)}k';
    return v.round().toString();
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) =>
      old.values != values || old.color != color;
}
