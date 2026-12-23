import 'dart:async';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/session_manager.dart';
import 'feed_screen.dart';
import '../theme/reem_theme.dart';

/// Mot de passe oublié : (1) e-mail ou téléphone du compte, (2) code reçu par e-mail + nouveau mot de passe.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, this.initialEmail = ''});
  final String initialEmail;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _auth = AuthService();
  late final _id = TextEditingController(text: widget.initialEmail);
  final _code = TextEditingController();
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  String? _ticket;
  bool _busy = false;
  String _error = '';
  String _info = '';
  int _cooldown = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _id.dispose();
    _code.dispose();
    _pass.dispose();
    _pass2.dispose();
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

  String _clean(Object e) => e.toString().replaceFirst('Exception: ', '');

  Future<void> _send() async {
    final id = _id.text.trim();
    if (id.isEmpty) {
      setState(() => _error = 'Saisis ton e-mail ou ton numéro de téléphone.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
      _info = '';
    });
    try {
      final res = await _auth.forgotPassword(id);
      _ticket = '${res['ticket']}';
      _info = '${res['message']}';
      _startCooldown();
    } catch (e) {
      _error = _clean(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _resend() async {
    if (_ticket == null) return _send();
    setState(() {
      _error = '';
      _info = '';
    });
    try {
      final res = await _auth.resendCode(_ticket!);
      _ticket = '${res['ticket']}';
      _info = 'Nouveau code envoyé.';
      _startCooldown();
    } catch (e) {
      _error = _clean(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _reset() async {
    if (_code.text.trim().length != 6) {
      setState(() => _error = 'Saisis les 6 chiffres du code.');
      return;
    }
    if (_pass.text.length < 8) {
      setState(() => _error = 'Le mot de passe doit contenir au moins 8 caractères.');
      return;
    }
    if (_pass.text != _pass2.text) {
      setState(() => _error = 'Les deux mots de passe ne correspondent pas.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final res = await _auth.resetPassword(_ticket!, _code.text.trim(), _pass.text, _pass2.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${res['message']}')));
      final token = res['access_token'];
      if (token is String && token.isNotEmpty) {
        // Connexion automatique avec le compte dont on vient de changer le mot de passe
        SessionManager().setSession(token, res['user'] is Map ? Map<String, dynamic>.from(res['user'] as Map) : {});
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const FeedScreen()),
          (route) => false,
        );
        return;
      }
      Navigator.of(context).pop(true);
      return;
    } catch (e) {
      _error = _clean(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final step2 = _ticket != null;
    InputDecoration dec(String hint, IconData icon) =>
        InputDecoration(hintText: hint, hintStyle: TextStyle(color: context.reem.textMuted), prefixIcon: Icon(icon, color: context.reem.textMuted));
    return Scaffold(
      backgroundColor: context.reem.background,
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: const Text('Mot de passe oublié')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  step2
                      ? 'Saisis le code reçu par e-mail et choisis un nouveau mot de passe.'
                      : 'Saisis l’e-mail ou le numéro de téléphone de ton compte. Nous envoyons un code à l’adresse e-mail du compte.',
                  style: TextStyle(color: context.reem.textMuted, height: 1.4),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _id,
                  enabled: !step2,
                  keyboardType: TextInputType.emailAddress,
                  style: TextStyle(color: context.reem.text),
                  decoration: dec('E-mail ou téléphone', Icons.alternate_email),
                ),
                if (step2) ...[
                  const SizedBox(height: 14),
                  TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6, style: TextStyle(color: context.reem.text, letterSpacing: 6, fontWeight: FontWeight.w800), decoration: dec('Code à 6 chiffres', Icons.pin_outlined).copyWith(counterText: '')),
                  const SizedBox(height: 14),
                  TextField(controller: _pass, obscureText: true, style: TextStyle(color: context.reem.text), decoration: dec('Nouveau mot de passe', Icons.lock)),
                  const SizedBox(height: 14),
                  TextField(controller: _pass2, obscureText: true, style: TextStyle(color: context.reem.text), decoration: dec('Confirmer le mot de passe', Icons.lock)),
                ],
                const SizedBox(height: 14),
                if (_error.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.red.withOpacity(0.2), borderRadius: BorderRadius.circular(8)),
                    child: Text(_error, style: const TextStyle(color: Colors.red, fontSize: 12)),
                  ),
                if (_info.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_info, style: const TextStyle(color: Colors.green, fontSize: 12))),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: _busy ? null : (step2 ? _reset : _send),
                  style: ElevatedButton.styleFrom(backgroundColor: ReemColors.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                  child: _busy
                      ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation(Colors.white)))
                      : Text(step2 ? 'Changer le mot de passe' : 'Envoyer le code', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
                if (step2)
                  TextButton(onPressed: _cooldown > 0 || _busy ? null : _resend, child: Text(_cooldown > 0 ? 'Renvoyer le code dans ${_cooldown}s' : 'Renvoyer le code')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
