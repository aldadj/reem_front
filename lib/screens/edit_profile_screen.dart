import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../services/account_service.dart';
import '../services/session_manager.dart';
import '../theme/reem_theme.dart';
import '../utils/media_url.dart';
import '../widgets/account_dialogs.dart';
import 'photo_crop_screen.dart';

/// Modification du profil : photo, nom, @nom d'utilisateur, bio, site web.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({
    super.key,
    required this.initialName,
    required this.initialUsername,
    required this.initialBio,
    required this.initialWebsite,
    this.initialPhotoUrl,
    required this.onProfileUpdated,
  });

  final String initialName;
  final String initialUsername;
  final String initialBio;
  final String initialWebsite;
  final String? initialPhotoUrl;
  final void Function(Map<String, dynamic>) onProfileUpdated;

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final AccountService _account = AccountService();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _username = TextEditingController();
  final TextEditingController _bio = TextEditingController();
  final TextEditingController _website = TextEditingController();

  Uint8List? _newPhotoBytes;
  String? _newPhotoName;
  String? _photoUrl;
  bool _saving = false;
  bool _removingPhoto = false;

  @override
  void initState() {
    super.initState();
    _name.text = widget.initialName;
    _username.text = widget.initialUsername;
    _bio.text = widget.initialBio;
    _website.text = widget.initialWebsite;
    _photoUrl = widget.initialPhotoUrl;
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _bio.dispose();
    _website.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickPhoto() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    if (file.bytes == null) {
      _toast('Impossible de lire cette image.');
      return;
    }
    if (!mounted) return;
    final cropped = await cropProfilePhoto(context, file.bytes!);
    if (cropped == null || !mounted) return;
    setState(() {
      _newPhotoBytes = cropped;
      _newPhotoName = 'photo_profil.png';
    });
  }

  Future<void> _removePhoto() async {
    if (_newPhotoBytes != null) {
      setState(() {
        _newPhotoBytes = null;
        _newPhotoName = null;
      });
      return;
    }
    setState(() => _removingPhoto = true);
    try {
      final user = await _account.deletePhoto();
      if (!mounted) return;
      setState(() => _photoUrl = null);
      widget.onProfileUpdated(user);
    } catch (e) {
      _toast('$e');
    } finally {
      if (mounted) setState(() => _removingPhoto = false);
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      _toast('Le nom ne peut pas être vide.');
      return;
    }

    setState(() => _saving = true);
    try {
      Map<String, dynamic> user = SessionManager().currentUser ?? {};
      if (_newPhotoBytes != null) {
        user = await _account.uploadPhoto(
          _newPhotoBytes!,
          _newPhotoName ?? 'photo.jpg',
        );
      }
      user = await _account.updateInfo(
        name: _name.text.trim(),
        username: _username.text.trim().replaceFirst('@', ''),
        bio: _bio.text.trim(),
        website: _website.text.trim(),
      );

      if (!mounted) return;
      widget.onProfileUpdated(user);
      Navigator.of(context).pop();
      _toast('Profil mis à jour.');
    } catch (e) {
      _toast('$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _dec(
    String hint,
    IconData icon, {
    String? prefix,
    String? helper,
  }) => InputDecoration(
    hintText: hint,
    prefixText: prefix,
    helperText: helper,
    helperStyle: TextStyle(color: context.reem.textMuted, fontSize: 11),
    prefixIcon: Icon(icon, color: ReemColors.primary, size: 20),
    filled: true,
    fillColor: context.reem.surfaceHigh,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: ReemColors.primary, width: 1.6),
    ),
  );

  Widget _card(String title, IconData icon, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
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
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: ReemColors.primary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: ReemColors.primary, size: 17),
            ),
            const SizedBox(width: 10),
            Text(
              title,
              style: TextStyle(
                color: context.reem.text,
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ...children,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final shownPhoto = absoluteMediaUrl(_photoUrl);
    final hasPhoto = _newPhotoBytes != null || shownPhoto != null;
    final email = SessionManager().currentUser?['email']?.toString() ?? '';
    final reem = context.reem;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    return Scaffold(
      backgroundColor: reem.background,
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: const Text('Modifier mon profil'),
        leading: IconButton(
          tooltip: 'Retour',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
      ),
      body: Stack(
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 100 + keyboard),
                children: [
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: reem.surface,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: reem.border),
                    ),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: _pickPhoto,
                          child: Stack(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(3),
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: ReemColors.gradient,
                                ),
                                child: CircleAvatar(
                                  radius: 42,
                                  backgroundColor: reem.surfaceHigh,
                                  backgroundImage: _newPhotoBytes != null
                                      ? MemoryImage(_newPhotoBytes!)
                                      : (shownPhoto != null
                                            ? NetworkImage(shownPhoto)
                                                  as ImageProvider
                                            : null),
                                  child: !hasPhoto
                                      ? Icon(
                                          Icons.person_rounded,
                                          color: reem.textMuted,
                                          size: 42,
                                        )
                                      : null,
                                ),
                              ),
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: CircleAvatar(
                                  radius: 15,
                                  backgroundColor: ReemColors.primary,
                                  child: const Icon(
                                    Icons.camera_alt_rounded,
                                    color: Colors.white,
                                    size: 15,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Ta photo de profil',
                                style: TextStyle(
                                  color: reem.text,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Ajoute une photo nette pour être reconnu.',
                                style: TextStyle(
                                  color: reem.textMuted,
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 4,
                                children: [
                                  TextButton.icon(
                                    onPressed: _pickPhoto,
                                    icon: const Icon(
                                      Icons.photo_library_outlined,
                                      size: 17,
                                    ),
                                    label: const Text('Changer'),
                                  ),
                                  if (hasPhoto)
                                    TextButton.icon(
                                      onPressed: _removingPhoto
                                          ? null
                                          : _removePhoto,
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 17,
                                        color: ReemColors.like,
                                      ),
                                      label: const Text(
                                        'Retirer',
                                        style: TextStyle(
                                          color: ReemColors.like,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _card(
                    'Informations personnelles',
                    Icons.person_outline_rounded,
                    [
                      TextField(
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        style: TextStyle(color: reem.text),
                        decoration: _dec('Ton nom', Icons.badge_outlined),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _username,
                        autocorrect: false,
                        style: TextStyle(color: reem.text),
                        decoration: _dec(
                          'ex. awa_ouedraogo',
                          Icons.alternate_email_rounded,
                          helper:
                              'Lettres, chiffres, points et tirets bas (3 à 30 caractères)',
                        ),
                      ),
                    ],
                  ),
                  _card('À propos de toi', Icons.edit_note_rounded, [
                    TextField(
                      controller: _bio,
                      maxLines: 4,
                      maxLength: 300,
                      style: TextStyle(color: reem.text),
                      decoration: _dec(
                        'Présente-toi en quelques mots…',
                        Icons.chat_bubble_outline_rounded,
                      ),
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      controller: _website,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      style: TextStyle(color: reem.text),
                      decoration: _dec(
                        'https://tonsite.com',
                        Icons.link_rounded,
                      ),
                    ),
                  ]),
                  _card('Sécurité du compte', Icons.shield_outlined, [
                    InputDecorator(
                      decoration: _dec('', Icons.alternate_email_rounded),
                      child: Text(
                        email.isEmpty ? 'Adresse e-mail' : email,
                        style: TextStyle(color: reem.textMuted),
                      ),
                    ),
                    const SizedBox(height: 6),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.lock_reset_rounded, color: reem.text),
                      title: Text(
                        'Changer le mot de passe',
                        style: TextStyle(color: reem.text),
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: reem.textMuted,
                      ),
                      onTap: () => showChangePasswordDialog(context),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.delete_forever_rounded,
                        color: ReemColors.like,
                      ),
                      title: const Text(
                        'Supprimer mon compte',
                        style: TextStyle(color: ReemColors.like),
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: reem.textMuted,
                      ),
                      onTap: () => showDeleteAccountDialog(context),
                    ),
                  ]),
                ],
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: keyboard + MediaQuery.paddingOf(context).bottom + 10,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 648),
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.check_rounded),
                    label: Text(
                      _saving
                          ? 'Enregistrement…'
                          : 'Enregistrer les modifications',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
