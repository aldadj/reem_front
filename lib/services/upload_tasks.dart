import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../widgets/publish_form.dart';
import 'auth_service.dart';
import 'direct_upload.dart';
import 'session_manager.dart';
import 'native_background_upload_stub.dart'
    if (dart.library.io) 'native_background_upload_io.dart';

/// Fichier prêt à envoyer (chemin sur mobile, octets sur le web).
class PreparedMedia {
  const PreparedMedia({this.path, this.bytes, this.fileName});

  final String? path;
  final Uint8List? bytes;
  final String? fileName;
}

enum UploadPhase { uploading, success, error }

/// Une publication en cours (vidéo ou story), suivie par la petite pastille de l'accueil.
class UploadJob {
  UploadJob({
    required this.label,
    this.progress = 0,
    this.phase = UploadPhase.uploading,
    this.message,
  });

  final String label;
  final double progress;
  final UploadPhase phase;
  final String? message;

  UploadJob copyWith({double? progress, UploadPhase? phase, String? message}) =>
      UploadJob(
        label: label,
        progress: progress ?? this.progress,
        phase: phase ?? this.phase,
        message: message ?? this.message,
      );
}

/// Publication en arrière-plan : l'écran de publication se ferme tout de suite,
/// l'envoi continue ici et l'accueil affiche un petit cercle de progression,
/// puis « Publication réussie ».
class UploadTasks {
  UploadTasks._();

  /// Publication affichée par la pastille (null = rien à montrer).
  static final ValueNotifier<UploadJob?> current = ValueNotifier<UploadJob?>(
    null,
  );

  /// Augmente à chaque publication réussie (l'accueil s'en sert pour se rafraîchir).
  static final ValueNotifier<int> publishedTick = ValueNotifier<int>(0);

  /// ID de la dernière vidéo publiée, consommé par l'accueil pour l'ouvrir.
  static final ValueNotifier<int?> publishedVideoId = ValueNotifier<int?>(null);

  static Future<void> _queue = Future<void>.value();
  static Timer? _hideTimer;
  static Future<void> Function()? _retry;

  static bool get busy => current.value?.phase == UploadPhase.uploading;

  /// Initialise le transfert natif sans dépendance au navigateur.
  static Future<void> init() async {
    if (kIsWeb) return;
    await NativeBackgroundUpload.init(_handleNativeUpdate);
  }

  static String _uploadKind(String metadata) => metadata.startsWith('story') ? 'story' : 'video';

  static void _handleNativeUpdate(NativeUploadEvent event) {
    final kind = event.kind;
    if (event.progress != null) {
      current.value = UploadJob(
        label: kind == 'story' ? 'Publication de la story…' : 'Publication de la vidéo…',
        progress: event.progress!,
      );
      return;
    }
    final result = event.result;
    if (result == null) return;
    if (result.success) {
      if (kind == 'video') _capturePublishedVideoId(result.body);
      current.value = UploadJob(
        label: kind == 'story' ? 'Publication de la story…' : 'Publication de la vidéo…',
        progress: 1,
        phase: UploadPhase.success,
        message: kind == 'story' ? 'Story publiée ✓' : 'Publication réussie ✓',
      );
      publishedTick.value++;
      _hideTimer?.cancel();
      _hideTimer = Timer(const Duration(seconds: 5), () {
        if (current.value?.phase == UploadPhase.success) current.value = null;
      });
    } else {
      current.value = UploadJob(
        label: kind == 'story' ? 'Publication de la story…' : 'Publication de la vidéo…',
        phase: UploadPhase.error,
        message: parsePublishError(result.error ?? ''),
      );
    }
  }

  static void _capturePublishedVideoId(String? body) {
    if (body == null || body.isEmpty) return;
    try {
      final payload = jsonDecode(body);
      final rawId = payload is Map && payload['video'] is Map
          ? (payload['video'] as Map)['id']
          : null;
      publishedVideoId.value = int.tryParse('$rawId');
    } catch (_) {}
  }

  static Future<NativeUploadResult> _nativeUpload({
    required String sourcePath,
    Uint8List? bytes,
    required String fileName,
    required String endpoint,
    required String fileField,
    required String kind,
    required String token,
    required Map<String, String> fields,
    required void Function(double) onProgress,
  }) async {
    return NativeBackgroundUpload.upload(
      sourcePath: sourcePath,
      bytes: bytes,
      fileName: fileName,
      endpoint: '${AuthService.baseUrl}$endpoint',
      fileField: fileField,
      kind: kind,
      token: token,
      fields: fields,
      onProgress: onProgress,
    );
  }

  static void dismiss() {
    _hideTimer?.cancel();
    _retry = null;
    current.value = null;
  }

  static void retry() {
    final again = _retry;
    if (again == null) return;
    _hideTimer?.cancel();
    _enqueue(again);
  }

  // ---------------------------------------------------------------------------
  // VIDÉO
  // ---------------------------------------------------------------------------

  static void publishVideo({
    String? path,
    Uint8List? bytes,
    String? fileName,
    String description = '',
    String visibility = 'public',
    Future<PreparedMedia?> Function()? prepare,
    Map<String, String> extraFields = const {},
  }) {
    // Brouillon : envoyé en privé (même un ancien serveur ne le rendrait pas public).
    if (visibility == 'draft') {
      visibility = 'private';
      extraFields = {...extraFields, 'is_draft': '1'};
    }
    publishedVideoId.value = null;
    _enqueue(
      () => _run(
        label: 'Publication de la vidéo…',
        successMessage: 'Publication réussie ✓',
        job: (onProgress) async {
          final token = SessionManager().authToken;
          if (token == null || token.isEmpty)
            return 'Tu dois être connecté pour publier.';

          var mPath = path;
          var mBytes = bytes;
          var mName = fileName;
          if (prepare != null) {
            final made = await prepare();
            if (made == null) return 'Impossible de préparer la vidéo.';
            mPath = made.path;
            mBytes = made.bytes;
            mName = made.fileName ?? mName;
          }

          if (_supportsNativeBackground) {
            final text = description.trim();
            final fields = <String, String>{'visibility': visibility, ...extraFields};
            if (text.isNotEmpty) {
              fields['title'] = titleFromCaption(text);
              fields['description'] = text;
            }
            final fileName = mName ?? _nameOf(mPath ?? 'video.mp4');
            final update = await _nativeUpload(
              sourcePath: mPath ?? '',
              bytes: mBytes,
              fileName: fileName,
              endpoint: '/videos',
              fileField: 'video',
              kind: 'video',
              token: token,
              fields: fields,
              onProgress: onProgress,
            );
            if (update.success) {
              _capturePublishedVideoId(update.body);
              return null;
            }
            return parsePublishError(update.error ?? '');
          }

          // Web : envoi direct vers le stockage (plus rapide, le petit serveur ne fait que valider).
          if (kIsWeb && DirectUpload.supported && mBytes != null) {
            final direct = await _publishVideoDirect(
              token: token,
              bytes: mBytes,
              name: mName ?? 'video.mp4',
              description: description,
              visibility: visibility,
              extraFields: extraFields,
              onProgress: onProgress,
            );
            if (direct != _directUnavailable) return direct;
            // sinon : on retombe sur l'envoi classique ci-dessous
          }

          final request =
              _ProgressRequest(
                  'POST',
                  Uri.parse('${AuthService.baseUrl}/videos'),
                  onProgress,
                )
                ..headers['Authorization'] = 'Bearer $token'
                ..headers['Accept'] = 'application/json';

          final text = description.trim();
          if (text.isNotEmpty) {
            request.fields['title'] = titleFromCaption(text);
            request.fields['description'] = text;
          }
          request.fields['visibility'] = visibility;
          // REEM MUSIC : morceau, passage et volumes
          request.fields.addAll(extraFields);

          final name = mName ?? _nameOf(mPath ?? 'video.mp4');
          final type = MediaType.parse(_mime(name));
          if (mBytes != null) {
            request.files.add(
              http.MultipartFile.fromBytes(
                'video',
                mBytes,
                filename: name,
                contentType: type,
              ),
            );
          } else if (mPath != null) {
            request.files.add(
              await http.MultipartFile.fromPath(
                'video',
                mPath,
                contentType: type,
              ),
            );
          } else {
            return 'Aucune vidéo à envoyer.';
          }

          final response = await http.Response.fromStream(await request.send());
          if (response.statusCode == 200 || response.statusCode == 201) {
            try {
              final payload = jsonDecode(response.body);
              final rawId = payload is Map && payload['video'] is Map
                  ? payload['video']['id']
                  : null;
              publishedVideoId.value = int.tryParse('$rawId');
            } catch (_) {}
            return null;
          }
          return parsePublishError(response.body);
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // STORY
  // ---------------------------------------------------------------------------

  static void publishStory({
    String? path,
    Uint8List? bytes,
    String? fileName,
    String? caption,
    Future<PreparedMedia?> Function()? prepare,
  }) {
    publishedVideoId.value = null;
    _enqueue(
      () => _run(
        label: 'Publication de la story…',
        successMessage: 'Story publiée ✓',
        job: (onProgress) async {
          final token = SessionManager().authToken;
          if (token == null || token.isEmpty)
            return 'Tu dois être connecté pour publier.';

          var mPath = path;
          var mBytes = bytes;
          var mName = fileName;
          if (prepare != null) {
            final made = await prepare();
            if (made == null) return 'Impossible de préparer la story.';
            mPath = made.path;
            mBytes = made.bytes;
            mName = made.fileName ?? mName;
          }

          if (_supportsNativeBackground) {
            final fields = <String, String>{};
            if (caption != null && caption.trim().isNotEmpty) {
              fields['caption'] = caption.trim();
            }
            final update = await _nativeUpload(
              sourcePath: mPath ?? '',
              bytes: mBytes,
              fileName: mName ?? _nameOf(mPath ?? 'story.mp4'),
              endpoint: '/stories',
              fileField: 'media',
              kind: 'story',
              token: token,
              fields: fields,
              onProgress: onProgress,
            );
            if (update.success) {
              return null;
            }
            return parsePublishError(update.error ?? '');
          }

          final request =
              _ProgressRequest(
                  'POST',
                  Uri.parse('${AuthService.baseUrl}/stories'),
                  onProgress,
                )
                ..headers['Authorization'] = 'Bearer $token'
                ..headers['Accept'] = 'application/json';
          if (caption != null && caption.trim().isNotEmpty)
            request.fields['caption'] = caption.trim();

          if (mBytes != null) {
            request.files.add(
              http.MultipartFile.fromBytes(
                'media',
                mBytes,
                filename: mName ?? 'story.mp4',
              ),
            );
          } else if (mPath != null) {
            request.files.add(
              await http.MultipartFile.fromPath('media', mPath),
            );
          } else {
            return 'Aucun fichier à envoyer.';
          }

          final response = await http.Response.fromStream(await request.send());
          if (response.statusCode == 201 || response.statusCode == 200)
            return null;
          try {
            final body = jsonDecode(response.body);
            if (body is Map) {
              final errors = body['errors'];
              if (errors is Map && errors.isNotEmpty) {
                final first = errors.values.first;
                if (first is List && first.isNotEmpty)
                  return first.first.toString();
              }
              if (body['message'] != null) return body['message'].toString();
            }
          } catch (_) {}
          return 'Impossible de publier la story.';
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // MÉCANIQUE
  // ---------------------------------------------------------------------------

  static void _enqueue(Future<void> Function() task) {
    _retry = task;
    _queue = _queue.then((_) => task()).catchError((_) {});
  }

  static Future<void> _run({
    required String label,
    required String successMessage,
    required Future<String?> Function(void Function(double) onProgress) job,
  }) async {
    _hideTimer?.cancel();
    current.value = UploadJob(label: label);
    // Web : on garde l'écran allumé pendant l'envoi (une veille interrompt la publication)
    await DirectUpload.keepAwake();

    String? error;
    try {
      error = await job((value) {
        final shown = value.clamp(0.0, 0.97).toDouble();
        final now = current.value;
        if (now != null &&
            now.phase == UploadPhase.uploading &&
            shown > now.progress) {
          current.value = now.copyWith(progress: shown);
        }
      });
    } catch (e) {
      debugPrint('Erreur publication : $e');
      final text = e.toString().replaceFirst('Exception: ', '');
      error = text.length > 4 && text.length < 160
          ? text
          : 'Échec de l\'envoi. Vérifie ta connexion.';
    }

    await DirectUpload.releaseAwake();

    if (error == null) {
      _retry = null;
      current.value = UploadJob(
        label: label,
        progress: 1,
        phase: UploadPhase.success,
        message: successMessage,
      );
      publishedTick.value++;
      _hideTimer = Timer(const Duration(seconds: 4), () {
        if (current.value?.phase == UploadPhase.success) current.value = null;
      });
    } else {
      current.value = UploadJob(
        label: label,
        phase: UploadPhase.error,
        message: error,
      );
    }
  }


  static const String _directUnavailable = '__direct_unavailable__';

  static String _extOf(String name) {
    final e = name.toLowerCase().split('.').last;
    const ok = {'mp4', 'mov', 'webm', 'mkv', 'avi', '3gp'};
    return ok.contains(e) ? e : 'mp4';
  }

  /// Demande une adresse signée au serveur.
  static Future<Map<String, dynamic>?> _presign(String token, String kind, String ext) async {
    try {
      final res = await http
          .post(
            Uri.parse('${AuthService.baseUrl}/videos/upload-url'),
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'kind': kind, 'ext': ext}),
          )
          .timeout(const Duration(seconds: 60));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic> && body['upload_url'] != null) return body;
      }
    } catch (_) {}
    return null;
  }

  /// Envoi direct : adresse signée -> PUT vers le stockage -> le serveur enregistre la publication.
  /// Renvoie null si réussi, un message d'erreur, ou [_directUnavailable] pour revenir à l'envoi classique.
  static Future<String?> _publishVideoDirect({
    required String token,
    required Uint8List bytes,
    required String name,
    required String description,
    required String visibility,
    required Map<String, String> extraFields,
    required void Function(double) onProgress,
  }) async {
    final ext = _extOf(name);
    final signed = await _presign(token, 'video', ext);
    if (signed == null) return _directUnavailable;

    final ok = await DirectUpload.put(
      signed['upload_url'].toString(),
      bytes,
      signed['content_type']?.toString() ?? _mime(name),
      (p) => onProgress(p * 0.95),
    );
    // Envoi direct refusé (souvent la règle CORS du stockage) : on passe par le serveur.
    if (!ok) return _directUnavailable;

    // Miniature (facultative)
    String? thumbKey;
    try {
      final jpeg = await DirectUpload.thumbnail(bytes, _mime(name));
      if (jpeg != null) {
        final t = await _presign(token, 'thumbnail', 'jpg');
        if (t != null && await DirectUpload.put(t['upload_url'].toString(), jpeg, 'image/jpeg', (_) {})) {
          thumbKey = t['key']?.toString();
        }
      }
    } catch (_) {}

    final fields = <String, String>{
      'video_key': signed['key'].toString(),
      'visibility': visibility,
      ...extraFields,
    };
    if (thumbKey != null) fields['thumbnail_key'] = thumbKey;
    final text = description.trim();
    if (text.isNotEmpty) {
      fields['title'] = titleFromCaption(text);
      fields['description'] = text;
    }
    final request = http.MultipartRequest('POST', Uri.parse('${AuthService.baseUrl}/videos'))
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/json'
      ..fields.addAll(fields);
    final response = await http.Response.fromStream(await request.send());
    if (response.statusCode == 200 || response.statusCode == 201) {
      _capturePublishedVideoId(response.body);
      return null;
    }
    return parsePublishError(response.body);
  }

  static String _nameOf(String path) {
    final parts = path.split(RegExp(r'[\\/]+'));
    return parts.isNotEmpty ? parts.last : path;
  }

  static bool get _supportsNativeBackground =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static String _mime(String name) {
    final ext = name.toLowerCase().split('.').last;
    switch (ext) {
      case 'mov':
        return 'video/quicktime';
      case 'webm':
        return 'video/webm';
      case 'avi':
        return 'video/x-msvideo';
      case 'mkv':
        return 'video/x-matroska';
      case '3gp':
        return 'video/3gpp';
      default:
        return 'video/mp4';
    }
  }
}

class _ProgressRequest extends http.MultipartRequest {
  _ProgressRequest(super.method, super.url, this.onProgress);

  final void Function(double) onProgress;

  @override
  http.ByteStream finalize() {
    final stream = super.finalize();
    final total = contentLength;
    var sent = 0;
    return http.ByteStream(
      stream.transform(
        StreamTransformer<List<int>, List<int>>.fromHandlers(
          handleData: (data, sink) {
            sent += data.length;
            if (total > 0) onProgress(sent / total);
            sink.add(data);
          },
        ),
      ),
    );
  }
}
