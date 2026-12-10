import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:url_launcher/url_launcher.dart';

import '../services/economy_service.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';
import 'auth_screen.dart';
import 'tools_screens.dart' show WalletScreen;

// ─────────────────────────────────────────────────────────────────────────────
// Outils communs
// ─────────────────────────────────────────────────────────────────────────────

/// Demande de se connecter si ce n'est pas fait. Retourne true si l'utilisateur est connecté.
Future<bool> ensureLogin(BuildContext context) async {
  if (SessionManager().isAuthenticated) return true;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => const AuthScreen()));
  return SessionManager().isAuthenticated;
}

void _snack(BuildContext context, String m) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));
}

/// Propose d'acheter des pièces quand il n'y en a pas assez.
Future<void> offerBuyCoins(BuildContext context, {String? text}) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ReemColors.surface,
      title: const Text('Il te faut des pièces'),
      content: Text(text ?? 'Tu n’as pas assez de pièces pour cette action. Tu peux en acheter avec Orange Money, Moov ou Wave.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Plus tard')),
        ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Acheter des pièces')),
      ],
    ),
  );
  if (go == true && context.mounted) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const CoinsScreen()));
  }
}

Widget _page(Widget child) => Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620), child: child));

// ─────────────────────────────────────────────────────────────────────────────
// Mes pièces : solde, achat, gains, historique
// ─────────────────────────────────────────────────────────────────────────────

class CoinsScreen extends StatefulWidget {
  const CoinsScreen({super.key});

  @override
  State<CoinsScreen> createState() => _CoinsScreenState();
}

class _CoinsScreenState extends State<CoinsScreen> {
  WalletInfo? _w;
  List<Map<String, dynamic>> _tx = [];
  bool _loading = true;
  bool _buying = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!SessionManager().isAuthenticated) {
      setState(() => _loading = false);
      return;
    }
    final w = await WalletInfo.load();
    final t = await Api.get('/wallet/transactions');
    if (!mounted) return;
    setState(() {
      _w = w ?? _w;
      final d = t.map['data'];
      if (d is List) _tx = [for (final e in d) if (e is Map) Map<String, dynamic>.from(e)];
      _loading = false;
    });
  }

  Future<void> _buy(Map<String, dynamic> pack) async {
    if (_buying) return;
    setState(() => _buying = true);
    final r = await Api.post('/coins/checkout', {'pack': pack['key']});
    if (!mounted) return;
    setState(() => _buying = false);
    if (!r.ok) {
      _snack(context, r.message);
      return;
    }
    final url = '${r.map['checkout_url']}';
    final id = int.tryParse('${r.map['payment_id']}') ?? 0;
    final opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!opened) {
      if (mounted) _snack(context, 'Impossible d’ouvrir la page de paiement.');
      return;
    }
    if (!mounted) return;
    final res = await showDialog<String>(context: context, barrierDismissible: false, builder: (_) => _PayWaitDialog(paymentId: id));
    if (!mounted) return;
    if (res == 'completed') _snack(context, 'Paiement reçu : tes pièces sont ajoutées !');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final w = _w;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mes pièces'),
        actions: [
          TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WalletScreen())),
            child: const Text('Points REEM'),
          ),
        ],
      ),
      body: !SessionManager().isAuthenticated
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.toll_rounded, size: 54, color: ReemColors.gold),
                  const SizedBox(height: 12),
                  const Text('Connecte-toi pour voir tes pièces.', textAlign: TextAlign.center),
                  const SizedBox(height: 14),
                  ElevatedButton(onPressed: () async {
                    if (await ensureLogin(context)) _load();
                  }, child: const Text('Se connecter')),
                ]),
              ),
            )
          : _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _page(ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      Row(children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(20)),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              const Row(children: [Icon(Icons.toll_rounded, color: Colors.white, size: 18), SizedBox(width: 6), Text('Mes pièces', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w700))]),
                              const SizedBox(height: 6),
                              Text('${w?.coins ?? 0}', style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900)),
                              if (w != null) Text('≈ ${fcfa((w.coins) * w.coinValue)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                            ]),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(color: ReemColors.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: ReemColors.border)),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              const Row(children: [Icon(Icons.account_balance_wallet_outlined, color: ReemColors.gold, size: 18), SizedBox(width: 6), Text('Mes gains', style: TextStyle(color: ReemColors.textMuted, fontWeight: FontWeight.w700))]),
                              const SizedBox(height: 6),
                              Text(fcfa(w?.earnings ?? 0), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                              const SizedBox(height: 6),
                              SizedBox(
                                height: 32,
                                child: ElevatedButton(
                                  style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14)),
                                  onPressed: () async {
                                    await Navigator.push(context, MaterialPageRoute(builder: (_) => const WithdrawScreen()));
                                    _load();
                                  },
                                  child: const Text('Retirer'),
                                ),
                              ),
                            ]),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 22),
                      const Text('Acheter des pièces', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(
                        'Paiement par Orange Money, Moov, Wave ou carte. Les pièces servent à envoyer des cadeaux, débloquer des séries et acheter dans la boutique.',
                        style: const TextStyle(color: ReemColors.textMuted, height: 1.35, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      if (w == null || w.packs.isEmpty)
                        const Padding(padding: EdgeInsets.all(16), child: Text('Les offres ne sont pas disponibles pour le moment.', style: TextStyle(color: ReemColors.textMuted)))
                      else
                        for (final p in w.packs)
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(color: ReemColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: ReemColors.border)),
                            child: ListTile(
                              leading: Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(color: ReemColors.gold.withValues(alpha: 0.16), shape: BoxShape.circle),
                                child: const Icon(Icons.toll_rounded, color: ReemColors.gold),
                              ),
                              title: Text('${p['coins']} pièces', style: const TextStyle(fontWeight: FontWeight.w800)),
                              trailing: ElevatedButton(
                                onPressed: _buying ? null : () => _buy(p),
                                child: Text(fcfa(int.tryParse('${p['price']}') ?? 0)),
                              ),
                            ),
                          ),
                      const SizedBox(height: 18),
                      const Text('Historique', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      if (_tx.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('Aucun mouvement.', style: TextStyle(color: ReemColors.textMuted))),
                      for (final t in _tx) _txTile(t),
                    ],
                  )),
                ),
    );
  }

  Widget _txTile(Map<String, dynamic> t) {
    final amount = int.tryParse('${t['amount']}') ?? 0;
    final coins = '${t['currency']}' == 'coins';
    final plus = amount >= 0;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: (plus ? Colors.green : ReemColors.like).withValues(alpha: 0.15),
        child: Icon(plus ? Icons.south_west_rounded : Icons.north_east_rounded, color: plus ? Colors.green : ReemColors.like, size: 20),
      ),
      title: Text('${t['description'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Text(
        '${plus ? '+' : '−'}${coins ? '${amount.abs()} pièces' : fcfa(amount.abs())}',
        style: TextStyle(color: plus ? Colors.green : ReemColors.like, fontWeight: FontWeight.w800),
      ),
    );
  }
}

/// Attente du paiement : vérifie toutes les 4 secondes auprès du serveur.
class _PayWaitDialog extends StatefulWidget {
  const _PayWaitDialog({required this.paymentId});
  final int paymentId;

  @override
  State<_PayWaitDialog> createState() => _PayWaitDialogState();
}

class _PayWaitDialogState extends State<_PayWaitDialog> {
  Timer? _timer;
  bool _checking = false;
  int _ticks = 0;
  String _status = 'pending';

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      _ticks++;
      _check();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking || !mounted) return;
    _checking = true;
    final r = await Api.get('/payments/${widget.paymentId}');
    _checking = false;
    if (!mounted) return;
    final s = '${r.map['status'] ?? 'pending'}';
    if (s != 'pending') {
      _timer?.cancel();
      Navigator.pop(context, s);
    } else {
      setState(() => _status = s);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: ReemColors.surface,
      title: const Text('Paiement en cours'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 4),
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(
            _ticks > 45
                ? 'Toujours en attente. Si tu as payé, appuie sur « J’ai payé » dans quelques instants.'
                : 'Termine le paiement dans l’autre fenêtre, puis reviens ici. Tes pièces arrivent dès la confirmation.',
            textAlign: TextAlign.center,
            style: const TextStyle(height: 1.35),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, _status), child: const Text('Fermer')),
        ElevatedButton(onPressed: _check, child: const Text('J’ai payé')),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Retrait des gains vers Orange Money / Moov
// ─────────────────────────────────────────────────────────────────────────────

class WithdrawScreen extends StatefulWidget {
  const WithdrawScreen({super.key});

  @override
  State<WithdrawScreen> createState() => _WithdrawScreenState();
}

class _WithdrawScreenState extends State<WithdrawScreen> {
  WalletInfo? _w;
  List<Map<String, dynamic>> _list = [];
  final _amount = TextEditingController();
  final _phone = TextEditingController();
  String? _method;
  bool _busy = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final w = await WalletInfo.load();
    final r = await Api.get('/withdrawals');
    if (!mounted) return;
    setState(() {
      _w = w;
      _method ??= w != null && w.methods.isNotEmpty ? '${w.methods.first['key']}' : null;
      if (r.json is List) _list = [for (final e in r.json as List) if (e is Map) Map<String, dynamic>.from(e)];
      _loading = false;
    });
  }

  int get _amt => int.tryParse(_amount.text.trim()) ?? 0;

  Future<void> _submit() async {
    final w = _w;
    if (w == null || _method == null) return;
    if (_amt < w.minWithdrawal) {
      _snack(context, 'Retrait minimum : ${fcfa(w.minWithdrawal)}.');
      return;
    }
    if (_amt > w.earnings) {
      _snack(context, 'Tu n’as pas assez de gains.');
      return;
    }
    final fee = (_amt * w.feePercent / 100).ceil();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ReemColors.surface,
        title: const Text('Confirmer le retrait'),
        content: Text('Tu vas recevoir ${fcfa(_amt - fee)} sur le ${_phone.text.trim()}${fee > 0 ? ' (frais : ${fcfa(fee)})' : ''}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Retirer')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    final r = await Api.post('/withdrawals', {'amount': _amt, 'method': _method, 'phone': _phone.text.trim()});
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      _amount.clear();
      final st = '${r.map['status']}';
      _snack(context, st == 'success' ? 'Retrait envoyé !' : 'Retrait en cours : tu recevras l’argent dans quelques instants.');
    } else {
      _snack(context, r.message);
    }
    _load();
  }

  Future<void> _refresh(int id) async {
    final r = await Api.post('/withdrawals/$id/refresh');
    if (!mounted) return;
    if (!r.ok) _snack(context, r.message);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final w = _w;
    return Scaffold(
      appBar: AppBar(title: const Text('Retirer mes gains')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : w == null
              ? const Center(child: Text('Connecte-toi pour retirer tes gains.'))
              : _page(ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(color: ReemColors.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: ReemColors.border)),
                      child: Column(children: [
                        const Text('Gains disponibles', style: TextStyle(color: ReemColors.textMuted)),
                        const SizedBox(height: 4),
                        Text(fcfa(w.earnings), style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900)),
                        const SizedBox(height: 6),
                        Text(
                          'Minimum ${fcfa(w.minWithdrawal)}${w.feePercent > 0 ? ' · frais ${w.feePercent}%' : ''}. Tu gagnes de l’argent avec les cadeaux reçus, tes séries débloquées et tes ventes.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: ReemColors.textMuted, fontSize: 12.5, height: 1.35),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 18),
                    if (w.openWithdrawal)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: ReemColors.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                        child: const Text('Un retrait est déjà en cours. Attends qu’il soit terminé pour en faire un autre.'),
                      )
                    else ...[
                      const Text('Recevoir sur', style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final m in w.methods)
                            ChoiceChip(
                              label: Text('${m['name']}'),
                              selected: _method == '${m['key']}',
                              onSelected: (_) => setState(() => _method = '${m['key']}'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(labelText: 'Numéro (8 chiffres)', prefixText: '+226  '),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _amount,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Montant à retirer (F CFA)',
                          suffix: TextButton(
                            onPressed: () => setState(() => _amount.text = '${w.earnings}'),
                            child: const Text('Tout'),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _busy || _method == null || _phone.text.trim().isEmpty || _amt <= 0 ? null : _submit,
                        child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Retirer'),
                      ),
                    ],
                    const SizedBox(height: 24),
                    const Text('Mes retraits', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                    if (_list.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Aucun retrait.', style: TextStyle(color: ReemColors.textMuted))),
                    for (final x in _list) _item(x),
                  ],
                )),
    );
  }

  Widget _item(Map<String, dynamic> x) {
    final st = '${x['status']}';
    final (label, color) = switch (st) {
      'success' => ('Envoyé', Colors.green),
      'failed' => ('Échoué', ReemColors.like),
      _ => ('En cours', ReemColors.accent),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${fcfa(int.tryParse('${x['payout_xof']}') ?? 0)} → ${x['phone']}', style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(st == 'failed' && x['failure_reason'] != null ? '${x['failure_reason']} (remboursé)' : '${x['created_at'] ?? ''}'.split('T').first),
      trailing: st == 'processing' || st == 'pending'
          ? TextButton(onPressed: () => _refresh(int.parse('${x['id']}')), child: const Text('Actualiser'))
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
              child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Cadeaux (live et vidéos)
// ─────────────────────────────────────────────────────────────────────────────

class GiftSent {
  GiftSent({required this.emoji, required this.name, required this.quantity, required this.sender});
  final String emoji;
  final String name;
  final int quantity;
  final String sender;
}

/// Feuille de cadeaux. [onSent] est appelé après un envoi réussi (le live l'utilise pour l'animer chez tous).
Future<void> showGiftSheet(
  BuildContext context, {
  required String targetType, // 'live' | 'video'
  required int targetId,
  required void Function(GiftSent sent) onSent,
}) async {
  if (!await ensureLogin(context)) return;
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF14101F),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => _GiftSheet(targetType: targetType, targetId: targetId, onSent: onSent),
  );
}

class _GiftSheet extends StatefulWidget {
  const _GiftSheet({required this.targetType, required this.targetId, required this.onSent});
  final String targetType;
  final int targetId;
  final void Function(GiftSent) onSent;

  @override
  State<_GiftSheet> createState() => _GiftSheetState();
}

class _GiftSheetState extends State<_GiftSheet> {
  List<Map<String, dynamic>> _gifts = [];
  int? _coins;
  String? _selected;
  int _qty = 1;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final g = await Api.get('/gifts');
    final w = await WalletInfo.load();
    if (!mounted) return;
    setState(() {
      if (g.json is List) _gifts = [for (final e in g.json as List) if (e is Map) Map<String, dynamic>.from(e)];
      _coins = w?.coins;
      if (_gifts.isNotEmpty) _selected ??= '${_gifts.first['key']}';
    });
  }

  Map<String, dynamic>? get _gift {
    for (final g in _gifts) {
      if ('${g['key']}' == _selected) return g;
    }
    return null;
  }

  int get _cost => (int.tryParse('${_gift?['coins']}') ?? 0) * _qty;

  Future<void> _send() async {
    final g = _gift;
    if (g == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await Api.post('/gifts/send', {
      'gift': g['key'],
      'target_type': widget.targetType,
      'target_id': widget.targetId,
      'quantity': _qty,
    });
    if (!mounted) return;
    if (r.ok) {
      final gm = r.map['gift'] is Map ? Map<String, dynamic>.from(r.map['gift'] as Map) : <String, dynamic>{};
      final sm = r.map['sender'] is Map ? Map<String, dynamic>.from(r.map['sender'] as Map) : <String, dynamic>{};
      widget.onSent(GiftSent(emoji: '${gm['emoji'] ?? g['emoji']}', name: '${gm['name'] ?? g['name']}', quantity: _qty, sender: '${sm['name'] ?? ''}'));
      setState(() {
        _coins = int.tryParse('${r.map['balance']}') ?? _coins;
        _busy = false;
      });
      HapticFeedback.lightImpact();
    } else if (r.needCoins) {
      setState(() => _busy = false);
      final nav = Navigator.of(context);
      nav.pop();
      if (nav.context.mounted) offerBuyCoins(nav.context);
    } else {
      setState(() {
        _busy = false;
        _error = r.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cost = _cost;
    final enough = _coins == null || _coins! >= cost;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 12),
            Row(children: [
              const Text('Envoyer un cadeau', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
              const Spacer(),
              GestureDetector(
                onTap: () {
                  final nav = Navigator.of(context);
                  nav.pop();
                  nav.push(MaterialPageRoute(builder: (_) => const CoinsScreen()));
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(color: ReemColors.gold.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(18)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.toll_rounded, color: ReemColors.gold, size: 17),
                    const SizedBox(width: 5),
                    Text('${_coins ?? '…'}', style: const TextStyle(color: ReemColors.gold, fontWeight: FontWeight.w900)),
                    const SizedBox(width: 4),
                    const Icon(Icons.add_circle_rounded, color: ReemColors.gold, size: 17),
                  ]),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            if (_gifts.isEmpty)
              const Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator())
            else
              Flexible(
                child: GridView.count(
                  shrinkWrap: true,
                  crossAxisCount: 4,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.86,
                  children: [
                    for (final g in _gifts)
                      GestureDetector(
                        onTap: () => setState(() => _selected = '${g['key']}'),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: _selected == '${g['key']}' ? 0.14 : 0.06),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: _selected == '${g['key']}' ? ReemColors.primary : Colors.transparent, width: 2),
                          ),
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                            Text('${g['emoji']}', style: const TextStyle(fontSize: 34)),
                            const SizedBox(height: 4),
                            Text('${g['name']}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 2),
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              const Icon(Icons.toll_rounded, color: ReemColors.gold, size: 12),
                              const SizedBox(width: 2),
                              Text('${g['coins']}', style: const TextStyle(color: ReemColors.gold, fontSize: 12, fontWeight: FontWeight.w800)),
                            ]),
                          ]),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Row(children: [
              for (final q in const [1, 5, 10])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(label: Text('×$q'), selected: _qty == q, onSelected: (_) => setState(() => _qty = q)),
                ),
              const Spacer(),
              ElevatedButton(
                onPressed: _busy || _gift == null ? null : _send,
                child: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(enough ? 'Envoyer · $cost' : 'Pas assez de pièces'),
              ),
            ]),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: ReemColors.like))),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Débloquer une saison de série
// ─────────────────────────────────────────────────────────────────────────────

/// Demande confirmation puis débloque. Retourne true si la saison est maintenant accessible.
Future<bool> unlockSeriesFlow(BuildContext context, {required int seriesId, required int price, required String title}) async {
  if (!await ensureLogin(context)) return false;
  if (!context.mounted) return false;
  final w = await WalletInfo.load();
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ReemColors.surface,
      title: const Text('Débloquer la saison'),
      content: Text('« $title » : accès à tous les épisodes pour $price pièces.\nTon solde : ${w?.coins ?? 0} pièces.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Débloquer · $price')),
      ],
    ),
  );
  if (ok != true) return false;
  final r = await Api.post('/series/$seriesId/unlock');
  if (!context.mounted) return false;
  if (r.ok) return true;
  if (r.needCoins) {
    await offerBuyCoins(context);
  } else {
    _snack(context, r.message);
  }
  return false;
}
