import 'package:flutter/material.dart';

import '../services/economy_service.dart';
import '../theme/reem_theme.dart';

/// Administration (comptes de ADMIN_EMAILS seulement) : valider les achats de pièces et payer les retraits.
/// Le serveur refuse tout accès aux autres comptes, même si quelqu'un trouvait cet écran.
class AdminPaymentsScreen extends StatefulWidget {
  const AdminPaymentsScreen({super.key});

  @override
  State<AdminPaymentsScreen> createState() => _AdminPaymentsScreenState();
}

class _AdminPaymentsScreenState extends State<AdminPaymentsScreen> {
  List<Map<String, dynamic>> _pay = [];
  List<Map<String, dynamic>> _wd = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  static List<Map<String, dynamic>> _list(dynamic v) => v is List ? [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)] : [];

  Future<void> _load() async {
    final a = await Api.get('/admin/payments');
    final b = await Api.get('/admin/withdrawals');
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = (!a.ok) ? a.message : null;
      _pay = _list(a.json);
      _wd = _list(b.json);
    });
  }

  void _msg(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _act(String path, {Map<String, dynamic>? body}) async {
    final r = await Api.post(path, body);
    if (!mounted) return;
    _msg(r.ok ? 'Fait.' : r.message);
    _load();
  }

  Future<String?> _ask(String title, String hint, {bool optional = true}) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ReemColors.surface,
        title: Text(title),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Retour')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Valider')),
        ],
      ),
    );
  }

  Future<void> _approve(Map<String, dynamic> p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ReemColors.surface,
        title: const Text('Valider ce paiement ?'),
        content: Text('Vérifie dans ton SMS / application Orange ou Moov que tu as bien reçu ${fcfa(int.tryParse('${p['amount_xof']}') ?? 0)} '
            'avec la référence ${p['tx_ref']}.\n\nLes ${p['coins']} pièces seront ajoutées tout de suite.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Retour')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('J’ai reçu l’argent')),
        ],
      ),
    );
    if (ok == true) _act('/admin/payments/${p['id']}/approve');
  }

  Future<void> _reject(Map<String, dynamic> p) async {
    final reason = await _ask('Refuser ce paiement', 'Motif (ex. montant non reçu)');
    if (reason != null) _act('/admin/payments/${p['id']}/reject', body: {'reason': reason.isEmpty ? 'Paiement non retrouvé' : reason});
  }

  Future<void> _paid(Map<String, dynamic> w) async {
    final ref = await _ask('Retrait envoyé', 'Référence de ton envoi (facultatif)');
    if (ref != null) _act('/admin/withdrawals/${w['id']}/paid', body: {'ref': ref});
  }

  Future<void> _rejectW(Map<String, dynamic> w) async {
    final reason = await _ask('Refuser ce retrait', 'Motif');
    if (reason != null) _act('/admin/withdrawals/${w['id']}/reject', body: {'reason': reason.isEmpty ? 'Retrait refusé' : reason});
  }

  Widget _who(Map<String, dynamic> x) {
    final u = x['user'] is Map ? Map<String, dynamic>.from(x['user'] as Map) : <String, dynamic>{};
    return Text('${u['name'] ?? ''} · ${u['email'] ?? ''}', style: const TextStyle(color: ReemColors.textMuted, fontSize: 12));
  }

  Widget _card(List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: ReemColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: ReemColors.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Administration'), actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded))]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(padding: const EdgeInsets.all(16), children: [
                        Text('Achats à vérifier (${_pay.length})', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        if (_pay.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Rien à vérifier.', style: TextStyle(color: ReemColors.textMuted))),
                        for (final p in _pay)
                          _card([
                            Text('${fcfa(int.tryParse('${p['amount_xof']}') ?? 0)} → ${p['coins']} pièces', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                            const SizedBox(height: 2),
                            _who(p),
                            const SizedBox(height: 6),
                            SelectableText('Réf. ${p['tx_ref']} · payé depuis ${p['payer_phone']}${p['operator'] != null ? ' (${p['operator']})' : ''}'),
                            const SizedBox(height: 10),
                            Row(children: [
                              Expanded(child: ElevatedButton(onPressed: () => _approve(p), child: const Text('Valider'))),
                              const SizedBox(width: 10),
                              Expanded(child: OutlinedButton(onPressed: () => _reject(p), child: const Text('Refuser'))),
                            ]),
                          ]),
                        const SizedBox(height: 18),
                        Text('Retraits à payer (${_wd.length})', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        if (_wd.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Aucun retrait en attente.', style: TextStyle(color: ReemColors.textMuted))),
                        for (final w in _wd)
                          _card([
                            Text('Envoyer ${fcfa(int.tryParse('${w['payout_xof']}') ?? 0)} au ${w['phone']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                            const SizedBox(height: 2),
                            _who(w),
                            const SizedBox(height: 4),
                            Text('${w['method']}'.contains('moov') ? 'Moov Money' : 'Orange Money', style: const TextStyle(color: ReemColors.textMuted, fontSize: 12.5)),
                            const SizedBox(height: 10),
                            Row(children: [
                              Expanded(child: ElevatedButton(onPressed: () => _paid(w), child: const Text('J’ai envoyé'))),
                              const SizedBox(width: 10),
                              Expanded(child: OutlinedButton(onPressed: () => _rejectW(w), child: const Text('Refuser'))),
                            ]),
                          ]),
                      ]),
                    ),
                  ),
                ),
    );
  }
}
