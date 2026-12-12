import 'dart:async';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../theme/reem_theme.dart';

/// Saisie du code à 6 chiffres reçu par e-mail à la première connexion Google.
/// Renvoie (pop) la réponse de connexion (access_token + user), ou null si on revient en arrière.
class ConfirmCodeScreen extends StatefulWidget {
  const ConfirmCodeScreen({super.key, required this.ticket, required this.email});
  final String ticket;
  final String email;

  @override
  State<ConfirmCodeScreen> createState() => _ConfirmCodeScreenState();
}

class _ConfirmCodeScreenState extends State<ConfirmCodeScreen> {
  final _auth = AuthService();
  final _code = TextEditingController();
  late String _ticket = widget.ticket;
  bool _busy = false;
  String _error = '';
  String _info = '';
  int _cooldown = 60;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startCooldown();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _startCooldown() {
    _timer?.cancel();
    setState(() => _cooldown = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _cooldown = _cooldown > 0 ? _cooldown - 1 : 0);
      if (_cooldown == 0) t.cancel();
    });
  }

  Future<void> _confirm() async {
    final code = _code.text.trim();
    if (code.length != 6) {
      setState(() => _error = 'Saisis les 6 chiffres du code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final res = await _auth.confirmGoogle(_ticket, code);
      if (mounted) Navigator.of(context).pop(res);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    setState(() {
      _error = '';
      _info = '';
    });
    try {
      final res = await _auth.resendCode(_ticket);
      _ticket = '${res['ticket']}';
      _startCooldown();
      if (mounted) setState(() => _info = 'Nouveau code envoyé.');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.reem.background,
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: const Text('Confirmer mon e-mail')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.mark_email_read_outlined, size: 56, color: ReemColors.primary),
                const SizedBox(height: 16),
                Text('Code envoyé à', textAlign: TextAlign.center, style: TextStyle(color: context.reem.textMuted)),
                const SizedBox(height: 4),
                Text(widget.email, textAlign: TextAlign.center, style: TextStyle(color: context.reem.text, fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 6),
                Text('Regarde aussi dans les courriers indésirables (spam).', textAlign: TextAlign.center, style: TextStyle(color: context.reem.textMuted, fontSize: 12)),
                const SizedBox(height: 24),
                TextField(
                  controller: _code,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  maxLength: 6,
                  style: TextStyle(color: context.reem.text, fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: 10),
                  decoration: const InputDecoration(counterText: '', hintText: '------'),
                  onChanged: (v) {
                    if (v.length == 6 && !_busy) _confirm();
                  },
                ),
                const SizedBox(height: 14),
                if (_error.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.red.withOpacity(0.2), borderRadius: BorderRadius.circular(8)),
                    child: Text(_error, style: const TextStyle(color: Colors.red, fontSize: 12)),
                  ),
                if (_info.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_info, textAlign: TextAlign.center, style: const TextStyle(color: Colors.green, fontSize: 12))),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: _busy ? null : _confirm,
                  style: ElevatedButton.styleFrom(backgroundColor: ReemColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                  child: _busy
                      ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation(Colors.white)))
                      : const Text('Confirmer', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _cooldown > 0 ? null : _resend,
                  child: Text(_cooldown > 0 ? 'Renvoyer le code dans ${_cooldown}s' : 'Renvoyer le code'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
