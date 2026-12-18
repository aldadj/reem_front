import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback;

import '../services/economy_service.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';
import 'auth_screen.dart';
import 'admin_payments_screen.dart';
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
      backgroundColor: context.reem.surface,
      title: const Text('Il te faut des pièces'),
      content: Text(text ?? 'Tu n’as pas assez de pièces pour cette action. Tu peux en acheter avec Orange Money ou Moov Money.'),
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
  List<Map<String, dynamic>> _orders = [];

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
    final o = await Api.get('/payments');
    if (!mounted) return;
    setState(() {
      _w = w ?? _w;
      if (o.json is List) _orders = [for (final e in o.json as List) if (e is Map) Map<String, dynamic>.from(e)];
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
    final sent = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => PayInstructionsScreen(payment: r.map, pack: pack)),
    );
    if (!mounted) return;
    if (sent == true) _snack(context, 'Demande envoyée ! Tes pièces arrivent dès que le paiement est vérifié.');
    _load();
  }

  Future<void> _removeTransaction(Map<String, dynamic> transaction) async {
    final id = transaction['id'];
    if (id == null) return;
    final result = await Api.delete('/wallet/transactions/$id');
    if (!mounted) return;
    if (!result.ok) {
      _snack(context, result.message);
      return;
    }
    setState(() => _tx.removeWhere((item) => '${item['id']}' == '$id'));
  }

  Future<void> _clearHistory() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Effacer l’historique ?'),
        content: const Text('Les mouvements disparaîtront de ton historique. Ton solde et tes transactions resteront inchangés.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Tout effacer')),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final result = await Api.delete('/wallet/transactions');
    if (!mounted) return;
    if (!result.ok) {
      _snack(context, result.message);
      return;
    }
    setState(() => _tx.clear());
  }

  @override
  Widget build(BuildContext context) {
    final w = _w;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mes pièces'),
        actions: [
          if (_w?.isAdmin == true)
            IconButton(
              tooltip: 'Administration',
              icon: const Icon(Icons.admin_panel_settings_outlined),
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminPaymentsScreen()));
                _load();
              },
            ),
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
                            decoration: BoxDecoration(color: context.reem.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: context.reem.border)),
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
                        'Paiement par Orange Money ou Moov Money (transfert vers nos numéros, puis vérification). Les pièces servent à envoyer des cadeaux, débloquer des séries et acheter dans la boutique.',
                        style: const TextStyle(color: ReemColors.textMuted, height: 1.35, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      if (w == null || w.packs.isEmpty)
                        const Padding(padding: EdgeInsets.all(16), child: Text('Les offres ne sont pas disponibles pour le moment.', style: TextStyle(color: ReemColors.textMuted)))
                      else
                        for (final p in w.packs)
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(color: context.reem.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: context.reem.border)),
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
                      if (_orders.any((o) => '${o['status']}' != 'completed')) ...[
                        const SizedBox(height: 18),
                        const Text('Mes achats en cours', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        for (final o in _orders.where((o) => '${o['status']}' != 'completed').take(6)) _orderTile(o),
                      ],
                      const SizedBox(height: 18),
                      Row(children: [
                        const Expanded(child: Text('Historique', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
                        if (_tx.isNotEmpty)
                          TextButton.icon(onPressed: _clearHistory, icon: const Icon(Icons.delete_sweep_outlined, size: 18), label: const Text('Tout effacer')),
                      ]),
                      if (_tx.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('Aucun mouvement.', style: TextStyle(color: ReemColors.textMuted))),
                      for (final t in _tx) _txTile(t),
                    ],
                  )),
                ),
    );
  }

  Widget _orderTile(Map<String, dynamic> o) {
    final st = '${o['status']}';
    final (label, color) = switch (st) {
      'submitted' => ('En vérification', ReemColors.accent),
      'pending' => ('À payer', ReemColors.primary),
      _ => ('Refusé', ReemColors.like),
    };
    final reason = '${o['reject_reason'] ?? ''}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${o['coins']} pièces · ${fcfa(int.tryParse('${o['amount_xof']}') ?? 0)}', style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(st == 'rejected' && reason.isNotEmpty ? reason : (o['tx_ref'] != null ? 'Réf. ${o['tx_ref']}' : '${o['created_at'] ?? ''}'.split('T').first)),
      onTap: st == 'pending'
          ? () {
              final pack = _w?.packs.where((p) => '${p['key']}' == '${o['pack_key']}').toList() ?? [];
              if (pack.isNotEmpty) _buy(pack.first);
            }
          : null,
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
        child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
      ),
    );
  }

  Widget _txTile(Map<String, dynamic> t) {
    final amount = int.tryParse('${t['amount']}') ?? 0;
    final coins = '${t['currency']}' == 'coins';
    final plus = amount >= 0;
    final date = DateTime.tryParse('${t['created_at'] ?? ''}')?.toLocal();
    final dateLabel = date == null ? '' : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year} · ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final other = t['counterparty'] is Map ? Map<String, dynamic>.from(t['counterparty'] as Map) : null;
    final gift = '${t['type'] ?? ''}'.startsWith('gift_');
    final person = other == null ? (gift ? '${t['description'] ?? ''}' : '') : '${t['type'] == 'gift_sent' ? 'Envoyé à' : 'Reçu de'} ${other['name'] ?? other['username'] ?? 'un membre'}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: (plus ? Colors.green : ReemColors.like).withValues(alpha: 0.15),
        child: Icon(plus ? Icons.south_west_rounded : Icons.north_east_rounded, color: plus ? Colors.green : ReemColors.like, size: 20),
      ),
      title: Text('${t['description'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (dateLabel.isNotEmpty) Text(dateLabel, style: const TextStyle(color: ReemColors.textMuted, fontSize: 11)),
        if (person.isNotEmpty) Text(person, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: gift ? ReemColors.primary : ReemColors.textMuted, fontSize: 12, fontWeight: gift ? FontWeight.w700 : FontWeight.w400)),
      ]),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('${plus ? '+' : '−'}${coins ? '${amount.abs()} pièces' : fcfa(amount.abs())}', style: TextStyle(color: plus ? Colors.green : ReemColors.like, fontWeight: FontWeight.w800)),
        PopupMenuButton<String>(
          tooltip: 'Options',
          onSelected: (value) { if (value == 'delete') _removeTransaction(t); },
          itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Supprimer de l’historique'))],
        ),
      ]),
    );
  }
}

/// Comment payer : envoyer l'argent à nos numéros, puis donner la référence reçue par SMS.
class PayInstructionsScreen extends StatefulWidget {
  const PayInstructionsScreen({super.key, required this.payment, required this.pack});
  final Map<String, dynamic> payment;
  final Map<String, dynamic> pack;

  @override
  State<PayInstructionsScreen> createState() => _PayInstructionsScreenState();
}

class _PayInstructionsScreenState extends State<PayInstructionsScreen> {
  final _ref = TextEditingController();
  final _phone = TextEditingController();
  String? _operator;
  bool _busy = false;

  List<Map<String, dynamic>> get _numbers {
    final n = widget.payment['numbers'];
    return n is List ? [for (final e in n) if (e is Map) Map<String, dynamic>.from(e)] : [];
  }

  int get _id => int.tryParse('${widget.payment['id']}') ?? 0;
  int get _amount => int.tryParse('${widget.payment['amount_xof']}') ?? 0;

  @override
  void initState() {
    super.initState();
    if (_numbers.isNotEmpty) _operator = '${_numbers.first['operator']}';
  }

  @override
  void dispose() {
    _ref.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final ref = _ref.text.trim();
    if (ref.length < 6) {
      _snack(context, 'Saisis la référence de la transaction (reçue par SMS).');
      return;
    }
    setState(() => _busy = true);
    final r = await Api.post('/payments/$_id/submit', {'tx_ref': ref, 'payer_phone': _phone.text.trim(), 'operator': _operator});
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      Navigator.pop(context, true);
    } else {
      final errs = r.map['errors'];
      final first = errs is Map && errs.isNotEmpty && errs.values.first is List ? '${(errs.values.first as List).first}' : null;
      _snack(context, first ?? r.message);
    }
  }

  Future<void> _cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.reem.surface,
        title: const Text('Annuler cette demande ?'),
        content: const Text('Si tu as déjà envoyé l’argent, ne l’annule pas : donne plutôt la référence.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Retour')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Annuler la demande')),
        ],
      ),
    );
    if (ok != true) return;
    await Api.post('/payments/$_id/cancel');
    if (mounted) Navigator.pop(context, false);
  }

  Widget _step(int n, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: ReemColors.primary, shape: BoxShape.circle),
            child: Text('$n', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final name = '${widget.payment['account_name'] ?? ''}';
    return Scaffold(
      appBar: AppBar(title: const Text('Payer mes pièces')),
      body: _page(ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(gradient: ReemColors.gradient, borderRadius: BorderRadius.circular(20)),
            child: Column(children: [
              Text('${widget.pack['coins']} pièces', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 4),
              Text(fcfa(_amount), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 34)),
              const Text('à envoyer exactement', style: TextStyle(color: Colors.white70)),
            ]),
          ),
          const SizedBox(height: 16),
          _step(1, 'Envoie ${fcfa(_amount)} par Orange Money ou Moov Money à l’un de ces numéros :'),
          for (final n in _numbers)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(color: context.reem.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: context.reem.border)),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${n['operator']}', style: const TextStyle(color: ReemColors.textMuted, fontSize: 12)),
                    Text('+226 ${n['number']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 20, letterSpacing: 1)),
                  ]),
                ),
                IconButton(
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: '${n['number']}'));
                    _snack(context, 'Numéro copié');
                  },
                ),
              ]),
            ),
          if (name.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10, left: 4), child: Text('Nom du compte : $name', style: const TextStyle(color: ReemColors.textMuted, fontSize: 12.5))),
          _step(2, 'Tu reçois un SMS de confirmation avec une référence (ID de transaction).'),
          _step(3, 'Saisis ci-dessous le numéro avec lequel tu as payé et cette référence. Nous vérifions, puis tes pièces sont ajoutées.'),
          const SizedBox(height: 6),
          if (_numbers.length > 1)
            Wrap(spacing: 8, children: [
              for (final n in _numbers)
                ChoiceChip(
                  label: Text('Payé via ${n['operator']}'),
                  selected: _operator == '${n['operator']}',
                  onSelected: (_) => setState(() => _operator = '${n['operator']}'),
                ),
            ]),
          const SizedBox(height: 10),
          TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Ton numéro (celui qui a payé)', prefixText: '+226  ')),
          const SizedBox(height: 10),
          TextField(controller: _ref, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Référence de la transaction')),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _busy ? null : _submit,
            child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('J’ai payé'),
          ),
          const SizedBox(height: 6),
          TextButton(onPressed: _cancel, child: const Text('Annuler cette demande')),
          const SizedBox(height: 4),
          const Text(
            'Ne partage jamais ton code secret. REEM ne te le demande jamais : seule la référence du SMS est nécessaire. Une même référence ne peut servir qu’une fois.',
            textAlign: TextAlign.center,
            style: TextStyle(color: ReemColors.textMuted, fontSize: 12, height: 1.35),
          ),
        ],
      )),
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
        backgroundColor: context.reem.surface,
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
      _snack(context, st == 'success' ? 'Retrait envoyé !' : 'Demande envoyée : tu recevras l’argent sur ton numéro après vérification.');
    } else {
      _snack(context, r.message);
    }
    _load();
  }

  Future<void> _refresh(int id) async {
    final r = await Api.post('/withdrawals/$id/cancel');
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
                      decoration: BoxDecoration(color: context.reem.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: context.reem.border)),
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
                        child: const Text('Un retrait est en attente de paiement. Attends qu’il soit payé (ou annule-le) pour en faire un autre.'),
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
      'success' => ('Payé', Colors.green),
      'failed' => ('Échoué', ReemColors.like),
      _ => ('En attente', ReemColors.accent),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${fcfa(int.tryParse('${x['payout_xof']}') ?? 0)} → ${x['phone']}', style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(st == 'failed' && x['failure_reason'] != null ? '${x['failure_reason']} (remboursé)' : '${x['created_at'] ?? ''}'.split('T').first),
      trailing: st == 'processing' || st == 'pending'
          ? TextButton(onPressed: () => _refresh(int.parse('${x['id']}')), child: const Text('Annuler'))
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
  required String targetType, // 'live' | 'video' | 'series'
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
      backgroundColor: context.reem.surface,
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
