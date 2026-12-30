import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/economy_service.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import 'economy_screens.dart';
import 'profile_screen.dart';

void _snack(BuildContext context, String m) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));
}

Widget _wrap(Widget child, {double max = 900}) => Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: max), child: child));

Widget _img(String? url, {double? w, double? h, BoxFit fit = BoxFit.cover}) {
  final u = absoluteMediaUrl(url);
  if (u == null) {
    return Container(width: w, height: h, color: ReemColors.surfaceHigh, child: const Icon(Icons.image_outlined, color: ReemColors.textMuted));
  }
  return Image.network(u, width: w, height: h, fit: fit, errorBuilder: (_, __, ___) => Container(width: w, height: h, color: ReemColors.surfaceHigh));
}

// ─────────────────────────────────────────────────────────────────────────────
// « Vendre sur REEM » : boutique, mes ventes, mes achats
// ─────────────────────────────────────────────────────────────────────────────

class MarketScreen extends StatefulWidget {
  const MarketScreen({super.key});

  @override
  State<MarketScreen> createState() => _MarketScreenState();
}

class _MarketScreenState extends State<MarketScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final _search = TextEditingController();
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _mine = [];
  List<Map<String, dynamic>> _sold = [];
  List<Map<String, dynamic>> _bought = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  static List<Map<String, dynamic>> _list(dynamic v) => v is List ? [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)] : [];

  Future<void> _loadProducts() async {
    final q = _search.text.trim();
    final r = await Api.get('/products${q.isEmpty ? '' : '?q=${Uri.encodeQueryComponent(q)}'}');
    if (mounted) setState(() => _products = _list(r.map['data']));
  }

  Future<void> _loadAll() async {
    await _loadProducts();
    if (SessionManager().isAuthenticated) {
      final m = await Api.get('/products/mine/list');
      final s = await Api.get('/orders/sold');
      final b = await Api.get('/orders/bought');
      if (mounted) {
        setState(() {
          _mine = _list(m.json);
          _sold = _list(s.json);
          _bought = _list(b.json);
        });
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _sell() async {
    if (!await ensureLogin(context)) return;
    if (!mounted) return;
    final done = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const SellProductScreen()));
    if (done == true) {
      _loadAll();
      _tabs.animateTo(1);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Vendre sur REEM'),
        bottom: TabBar(controller: _tabs, tabs: const [Tab(text: 'Boutique'), Tab(text: 'Mes ventes'), Tab(text: 'Mes achats')]),
        actions: [IconButton(tooltip: 'Mes pièces', icon: const Icon(Icons.toll_rounded), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CoinsScreen())))],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _sell,
        backgroundColor: ReemColors.primary,
        icon: const Icon(Icons.add_rounded, color: Colors.white),
        label: const Text('Vendre', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(controller: _tabs, children: [_shop(), _sales(), _purchases()]),
    );
  }

  // ── Boutique ──
  Widget _shop() {
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: _wrap(CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _loadProducts(),
                decoration: InputDecoration(
                  hintText: 'Rechercher un article…',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: _loadProducts),
                ),
              ),
            ),
          ),
          if (_products.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: Padding(padding: EdgeInsets.all(30), child: Text('Aucun article pour le moment.\nSois le premier à vendre !', textAlign: TextAlign.center, style: TextStyle(color: ReemColors.textMuted)))),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 100),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 220, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.72),
                delegate: SliverChildBuilderDelegate((context, i) => _productCard(_products[i]), childCount: _products.length),
              ),
            ),
        ],
      )),
    );
  }

  Widget _productCard(Map<String, dynamic> p) {
    final images = p['images'] is List ? p['images'] as List : [];
    return GestureDetector(
      onTap: () async {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => ProductDetailScreen(id: int.parse('${p['id']}'))));
        _loadAll();
      },
      child: Container(
        decoration: BoxDecoration(color: context.reem.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: context.reem.border)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: SizedBox(width: double.infinity, child: _img(images.isNotEmpty ? '${images.first}' : null))),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['title']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                const SizedBox(height: 4),
                Text(fcfa(int.tryParse('${p['price_xof']}') ?? 0), style: const TextStyle(color: ReemColors.accent, fontWeight: FontWeight.w900)),
                if ('${p['city'] ?? ''}'.isNotEmpty) Text('${p['city']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: ReemColors.textMuted, fontSize: 11.5)),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  // ── Mes ventes : mes articles + commandes reçues ──
  Widget _sales() {
    if (!SessionManager().isAuthenticated) return _loginHint('pour vendre');
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: _wrap(ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 100),
        children: [
          const Text('Mes articles', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          if (_mine.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Tu ne vends rien pour l’instant. Appuie sur « Vendre ».', style: TextStyle(color: ReemColors.textMuted))),
          for (final p in _mine) _myProductTile(p),
          const SizedBox(height: 20),
          const Text('Commandes reçues', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          if (_sold.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Aucune commande.', style: TextStyle(color: ReemColors.textMuted))),
          for (final o in _sold) _OrderCard(order: o, seller: true, onChanged: _loadAll),
        ],
      )),
    );
  }

  Widget _myProductTile(Map<String, dynamic> p) {
    final images = p['images'] is List ? p['images'] as List : [];
    final hidden = '${p['status']}' == 'hidden';
    return Container(
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(color: context.reem.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: context.reem.border)),
      child: ListTile(
        leading: ClipRRect(borderRadius: BorderRadius.circular(10), child: _img(images.isNotEmpty ? '${images.first}' : null, w: 52, h: 52)),
        title: Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text('${fcfa(int.tryParse('${p['price_xof']}') ?? 0)} · stock ${p['stock']}${hidden ? ' · masqué' : ''}'),
        trailing: PopupMenuButton<String>(
          onSelected: (v) async {
            if (v == 'hide') await Api.put('/products/${p['id']}', {'status': hidden ? 'active' : 'hidden'});
            if (v == 'stock') await _askStock(p);
            if (v == 'delete') await Api.delete('/products/${p['id']}');
            _loadAll();
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'stock', child: Text('Changer le stock')),
            PopupMenuItem(value: 'hide', child: Text(hidden ? 'Réafficher' : 'Masquer')),
            const PopupMenuItem(value: 'delete', child: Text('Retirer de la vente')),
          ],
        ),
      ),
    );
  }

  Future<void> _askStock(Map<String, dynamic> p) async {
    final c = TextEditingController(text: '${p['stock']}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.reem.surface,
        title: const Text('Stock disponible'),
        content: TextField(controller: c, keyboardType: TextInputType.number),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    final n = int.tryParse(c.text.trim());
    if (ok == true && n != null && n >= 0) await Api.put('/products/${p['id']}', {'stock': n});
  }

  // ── Mes achats ──
  Widget _purchases() {
    if (!SessionManager().isAuthenticated) return _loginHint('pour voir tes achats');
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: _wrap(ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 100),
        children: [
          if (_bought.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Center(child: Text('Tu n’as encore rien acheté.', style: TextStyle(color: ReemColors.textMuted)))),
          for (final o in _bought) _OrderCard(order: o, seller: false, onChanged: _loadAll),
        ],
      )),
    );
  }

  Widget _loginHint(String why) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Connecte-toi $why.'),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: () async {
              if (await ensureLogin(context)) _loadAll();
            },
            child: const Text('Se connecter'),
          ),
        ]),
      );
}

class _OrderCard extends StatefulWidget {
  const _OrderCard({required this.order, required this.seller, required this.onChanged});
  final Map<String, dynamic> order;
  final bool seller;
  final Future<void> Function() onChanged;

  @override
  State<_OrderCard> createState() => _OrderCardState();
}

class _OrderCardState extends State<_OrderCard> {
  bool _busy = false;

  Future<void> _act(String action, {String? confirmText}) async {
    if (confirmText != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: context.reem.surface,
          content: Text(confirmText),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Oui')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy = true);
    final r = await Api.post('/orders/${widget.order['id']}/$action');
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) _snack(context, r.message);
    await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final st = '${o['status']}';
    final product = o['product'] is Map ? Map<String, dynamic>.from(o['product'] as Map) : <String, dynamic>{};
    final other = widget.seller ? o['buyer'] : o['seller'];
    final (label, color) = switch (st) {
      'paid' => ('Payée', ReemColors.accent),
      'shipped' => ('Expédiée', ReemColors.primary),
      'completed' => ('Terminée', Colors.green),
      _ => ('Annulée', ReemColors.like),
    };
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: context.reem.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: context.reem.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            ClipRRect(borderRadius: BorderRadius.circular(10), child: _img(product['image']?.toString(), w: 52, h: 52)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${product['title'] ?? 'Article'} ×${o['quantity']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text('${fcfa(int.tryParse('${o['total_xof']}') ?? 0)} · ${widget.seller ? 'acheteur' : 'vendeur'} : ${other is Map ? other['name'] : ''}', style: const TextStyle(color: ReemColors.textMuted, fontSize: 12.5)),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
              child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
            ),
          ]),
          if (widget.seller && (st == 'paid' || st == 'shipped')) ...[
            const SizedBox(height: 8),
            Text('Livrer à : ${o['delivery_name']} · ${o['delivery_phone']}${'${o['delivery_city'] ?? ''}'.isNotEmpty ? ' · ${o['delivery_city']}' : ''}${'${o['delivery_note'] ?? ''}'.isNotEmpty ? '\n${o['delivery_note']}' : ''}', style: const TextStyle(fontSize: 13, height: 1.35)),
            const SizedBox(height: 6),
            Text('Tu recevras ${fcfa(int.tryParse('${o['seller_amount_xof']}') ?? 0)} quand l’acheteur confirme la réception.', style: const TextStyle(color: ReemColors.textMuted, fontSize: 12)),
          ],
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            if (widget.seller && st == 'paid') ElevatedButton(onPressed: _busy ? null : () => _act('ship'), child: const Text('J’ai expédié')),
            if (!widget.seller && st == 'shipped') ElevatedButton(onPressed: _busy ? null : () => _act('confirm', confirmText: 'Tu as bien reçu ton article ? L’argent sera versé au vendeur.'), child: const Text('J’ai reçu l’article')),
            if ((!widget.seller && st == 'paid') || (widget.seller && (st == 'paid' || st == 'shipped')))
              OutlinedButton(onPressed: _busy ? null : () => _act('cancel', confirmText: 'Annuler la commande ? L’acheteur récupère ses pièces.'), child: const Text('Annuler')),
          ]),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Fiche article + achat
// ─────────────────────────────────────────────────────────────────────────────

class ProductDetailScreen extends StatefulWidget {
  const ProductDetailScreen({super.key, required this.id});
  final int id;

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  Map<String, dynamic>? _p;
  bool _loading = true;
  int _imgIndex = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Api.get('/products/${widget.id}');
    if (!mounted) return;
    setState(() {
      _p = r.ok ? r.map : null;
      _loading = false;
    });
  }

  bool get _mine => _p?['seller'] is Map && '${(_p!['seller'] as Map)['id']}' == '${SessionManager().currentUser?['id']}';

  Future<void> _buy() async {
    if (!await ensureLogin(context)) return;
    if (!mounted) return;
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.reem.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _BuySheet(product: _p!),
    );
    if (done == true && mounted) {
      _snack(context, 'Commande passée ! Suis-la dans « Mes achats ».');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final images = p?['images'] is List ? p!['images'] as List : [];
    return Scaffold(
      appBar: AppBar(title: Text(p?['title']?.toString() ?? 'Article')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : p == null
              ? const Center(child: Text('Article introuvable.'))
              : _wrap(ListView(
                  padding: const EdgeInsets.only(bottom: 110),
                  children: [
                    AspectRatio(
                      aspectRatio: 1,
                      child: Stack(children: [
                        PageView(
                          onPageChanged: (i) => setState(() => _imgIndex = i),
                          children: [for (final u in images) _img_(u)],
                        ),
                        if (images.length > 1)
                          Positioned(
                            bottom: 10,
                            left: 0,
                            right: 0,
                            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                              for (var i = 0; i < images.length; i++)
                                Container(margin: const EdgeInsets.all(3), width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: i == _imgIndex ? Colors.white : Colors.white38)),
                            ]),
                          ),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${p['title']}', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
                        const SizedBox(height: 6),
                        Row(children: [
                          Text(fcfa(int.tryParse('${p['price_xof']}') ?? 0), style: const TextStyle(color: ReemColors.accent, fontSize: 22, fontWeight: FontWeight.w900)),
                          const SizedBox(width: 10),
                          Text('${p['price_coins']} pièces', style: const TextStyle(color: ReemColors.gold, fontWeight: FontWeight.w800)),
                        ]),
                        const SizedBox(height: 4),
                        Text('Stock : ${p['stock']}${'${p['city'] ?? ''}'.isNotEmpty ? ' · ${p['city']}' : ''}', style: const TextStyle(color: ReemColors.textMuted)),
                        if ('${p['description'] ?? ''}'.isNotEmpty) ...[const SizedBox(height: 12), Text('${p['description']}', style: const TextStyle(height: 1.45))],
                        const SizedBox(height: 14),
                        if (p['seller'] is Map)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
                            title: Text('Vendu par ${(p['seller'] as Map)['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: const Text('Voir le profil'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () {
                              final id = int.tryParse('${(p['seller'] as Map)['id']}');
                              if (id == null) return;
                              Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(userId: id)));
                            },
                          ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: ReemColors.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                          child: const Text('Paiement protégé : ton argent n’est versé au vendeur qu’après ta confirmation de réception. Tu peux annuler tant que l’article n’est pas expédié.', style: TextStyle(height: 1.35, fontSize: 13)),
                        ),
                      ]),
                    ),
                  ],
                )),
      bottomNavigationBar: p == null || _mine
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: ElevatedButton(onPressed: (int.tryParse('${p['stock']}') ?? 0) > 0 ? _buy : null, child: Text((int.tryParse('${p['stock']}') ?? 0) > 0 ? 'Acheter · ${p['price_coins']} pièces' : 'Épuisé')),
              ),
            ),
    );
  }

  Widget _img_(dynamic u) => _img('$u');
}

class _BuySheet extends StatefulWidget {
  const _BuySheet({required this.product});
  final Map<String, dynamic> product;

  @override
  State<_BuySheet> createState() => _BuySheetState();
}

class _BuySheetState extends State<_BuySheet> {
  final _name = TextEditingController(text: '${SessionManager().currentUser?['name'] ?? ''}');
  final _phone = TextEditingController();
  final _city = TextEditingController();
  final _note = TextEditingController();
  int _qty = 1;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _city.dispose();
    _note.dispose();
    super.dispose();
  }

  int get _stock => int.tryParse('${widget.product['stock']}') ?? 1;
  int get _unitCoins => int.tryParse('${widget.product['price_coins']}') ?? 0;

  Future<void> _go() async {
    if (_name.text.trim().isEmpty || _phone.text.trim().isEmpty) {
      setState(() => _error = 'Indique ton nom et ton numéro pour la livraison.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await Api.post('/products/${widget.product['id']}/buy', {
      'quantity': _qty,
      'delivery_name': _name.text.trim(),
      'delivery_phone': _phone.text.trim(),
      'delivery_city': _city.text.trim(),
      'delivery_note': _note.text.trim(),
    });
    if (!mounted) return;
    if (r.ok) {
      Navigator.pop(context, true);
    } else if (r.needCoins) {
      setState(() => _busy = false);
      final nav = Navigator.of(context);
      nav.pop(false);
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
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, MediaQuery.viewInsetsOf(context).bottom + 14),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Livraison', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 10),
            TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nom du destinataire')),
            const SizedBox(height: 8),
            TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone')),
            const SizedBox(height: 8),
            TextField(controller: _city, decoration: const InputDecoration(labelText: 'Ville / quartier')),
            const SizedBox(height: 8),
            TextField(controller: _note, decoration: const InputDecoration(labelText: 'Précisions (facultatif)')),
            const SizedBox(height: 10),
            Row(children: [
              const Text('Quantité', style: TextStyle(fontWeight: FontWeight.w700)),
              IconButton(onPressed: _qty > 1 ? () => setState(() => _qty--) : null, icon: const Icon(Icons.remove_circle_outline)),
              Text('$_qty', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              IconButton(onPressed: _qty < _stock && _qty < 50 ? () => setState(() => _qty++) : null, icon: const Icon(Icons.add_circle_outline)),
            ]),
            if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: const TextStyle(color: ReemColors.like))),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _busy ? null : _go,
                child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text('Payer ${_unitCoins * _qty} pièces'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Mettre un article en vente
// ─────────────────────────────────────────────────────────────────────────────

class SellProductScreen extends StatefulWidget {
  const SellProductScreen({super.key});

  @override
  State<SellProductScreen> createState() => _SellProductScreenState();
}

class _SellProductScreenState extends State<SellProductScreen> {
  final _title = TextEditingController();
  final _desc = TextEditingController();
  final _price = TextEditingController();
  final _stock = TextEditingController(text: '1');
  final _city = TextEditingController();
  List<PlatformFile> _files = [];
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    _price.dispose();
    _stock.dispose();
    _city.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: true, withData: kIsWeb);
    if (r != null) setState(() => _files = r.files.take(4).toList());
  }

  Future<void> _submit() async {
    final price = int.tryParse(_price.text.trim()) ?? 0;
    final stock = int.tryParse(_stock.text.trim()) ?? 0;
    if (_title.text.trim().isEmpty || price < 100 || stock < 1 || _files.isEmpty) {
      _snack(context, 'Ajoute au moins une photo, un titre, un prix (100 F minimum) et un stock.');
      return;
    }
    setState(() => _busy = true);
    final parts = <http.MultipartFile>[];
    for (final f in _files) {
      if (kIsWeb && f.bytes != null) {
        parts.add(http.MultipartFile.fromBytes('images[]', f.bytes!, filename: f.name));
      } else if (f.path != null) {
        parts.add(await http.MultipartFile.fromPath('images[]', f.path!));
      }
    }
    final r = await Api.multipart('/products', {
      'title': _title.text.trim(),
      'description': _desc.text.trim(),
      'price_xof': '$price',
      'stock': '$stock',
      'city': _city.text.trim(),
    }, parts);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      Navigator.pop(context, true);
    } else {
      _snack(context, r.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mettre en vente')),
      body: _wrap(ListView(
        padding: const EdgeInsets.all(16),
        children: [
          GestureDetector(
            onTap: _pick,
            child: Container(
              height: 120,
              decoration: BoxDecoration(color: context.reem.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: context.reem.border)),
              child: _files.isEmpty
                  ? const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(Icons.add_photo_alternate_outlined, size: 36, color: ReemColors.textMuted),
                      SizedBox(height: 6),
                      Text('Ajouter jusqu’à 4 photos', style: TextStyle(color: ReemColors.textMuted)),
                    ])
                  : ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.all(10),
                      children: [
                        for (final f in _files)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: f.bytes != null ? Image.memory(f.bytes!, width: 100, height: 100, fit: BoxFit.cover) : Container(width: 100, height: 100, color: context.reem.surfaceHigh, child: const Icon(Icons.image_rounded)),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(controller: _title, maxLength: 120, decoration: const InputDecoration(labelText: 'Nom de l’article')),
          TextField(controller: _desc, maxLines: 4, maxLength: 2000, decoration: const InputDecoration(labelText: 'Description')),
          Row(children: [
            Expanded(child: TextField(controller: _price, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Prix (F CFA)'))),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: _stock, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantité en stock'))),
          ]),
          const SizedBox(height: 8),
          TextField(controller: _city, decoration: const InputDecoration(labelText: 'Ville')),
          const SizedBox(height: 10),
          const Text(
            'L’acheteur paie en pièces REEM. REEM garde l’argent jusqu’à la confirmation de réception, puis te le verse dans « Mes gains » (une commission est retenue). Tu pourras le retirer sur Orange Money ou Moov.',
            style: TextStyle(color: ReemColors.textMuted, height: 1.4, fontSize: 13),
          ),
          const SizedBox(height: 16),
          ElevatedButton(onPressed: _busy ? null : _submit, child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Publier l’article')),
        ],
      ), max: 620),
    );
  }
}
