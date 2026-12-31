import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:path_provider/path_provider.dart';

import 'reem_filters.dart';

/// Un morceau de la ligne de montage : une vidéo (coupée entre [startMs] et [endMs])
/// ou une photo affichée pendant [endMs] - [startMs].
class ClipSpec {
  const ClipSpec({required this.path, required this.isImage, required this.startMs, required this.endMs, this.speed = 1.0});

  final String path;
  final bool isImage;
  final double startMs;
  final double endMs;

  final double speed; // 0,3 à 3 (1 = normal) ; ignoré pour les photos

  double get durationMs => endMs - startMs;

  /// Durée dans la vidéo finale (après changement de vitesse)
  double get outMs => isImage ? durationMs : durationMs / speed.clamp(0.3, 3.0);
}

class VideoEditService {
  static const int _width = 720;
  static const int _height = 1280;
  static const int _photoDurationSeconds = 3;
  static const Set<String> _imageExtensions = {
    'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'bmp', 'gif',
  };

  Future<Duration> getDuration(String videoPath) async {
    final session = await FFprobeKit.getMediaInformation(videoPath);
    final seconds = double.tryParse(
      session.getMediaInformation()?.getDuration() ?? '',
    );
    if (seconds == null || seconds <= 0) {
      throw Exception('Durée de vidéo introuvable.');
    }
    return Duration(milliseconds: (seconds * 1000).round());
  }

  Future<String> createSlideshow(List<String> imagePaths) async {
    if (imagePaths.isEmpty) {
      throw ArgumentError('Sélectionnez au moins une photo.');
    }

    final directory = await getTemporaryDirectory();
    final outputPath =
        '${directory.path}${Platform.pathSeparator}reem_slideshow_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final arguments = <String>['-y'];

    for (final imagePath in imagePaths) {
      if (!File(imagePath).existsSync()) {
        throw FileSystemException('Photo introuvable.', imagePath);
      }
      arguments.addAll([
        '-loop',
        '1',
        '-t',
        '$_photoDurationSeconds',
        '-i',
        imagePath,
      ]);
    }

    final filters = <String>[];
    for (var index = 0; index < imagePaths.length; index++) {
      filters.add(
        '[$index:v]scale=$_width:$_height:force_original_aspect_ratio=decrease,'
        'pad=$_width:$_height:(ow-iw)/2:(oh-ih)/2,setsar=1,format=yuv420p,'
        'setpts=PTS-STARTPTS[v$index]',
      );
    }
    final inputs = List.generate(imagePaths.length, (index) => '[v$index]').join();
    filters.add('$inputs concat=n=${imagePaths.length}:v=1:a=0[outv]');

    arguments.addAll([
      '-filter_complex',
      filters.join(';'),
      '-map',
      '[outv]',
      '-an',
      '-r',
      '30',
      '-c:v',
      'mpeg4',
      '-q:v',
      '4',
      '-t',
      '${imagePaths.length * _photoDurationSeconds}',
      '-movflags',
      '+faststart',
      outputPath,
    ]);

    await _run(arguments, outputPath);
    return outputPath;
  }

  // ---------------------------------------------------------------------------
  // FUSION DE PLUSIEURS MÉDIAS (vidéos et/ou photos, dans l'ordre donné)
  // ---------------------------------------------------------------------------

  bool _isImage(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return false;
    return _imageExtensions.contains(path.substring(dot + 1).toLowerCase());
  }

  Future<bool> _hasAudio(String videoPath) async {
    try {
      final session = await FFprobeKit.getMediaInformation(videoPath);
      final streams = session.getMediaInformation()?.getStreams() ?? const [];
      return streams.any((stream) => stream.getType() == 'audio');
    } catch (_) {
      return false;
    }
  }

  /// Assemble des vidéos et des photos en une seule vidéo 720x1280.
  ///
  /// Chaque média est d'abord converti au même format (taille, images/s,
  /// audio), puis les morceaux sont collés bout à bout sans ré-encodage.
  /// Une photo dure [_photoDurationSeconds] secondes. Les vidéos sans son
  /// reçoivent un silence pour que le résultat reste homogène.
  Future<String> mergeMedia(List<String> mediaPaths) async {
    if (mediaPaths.isEmpty) {
      throw ArgumentError('Sélectionnez au moins un média.');
    }
    for (final path in mediaPaths) {
      if (!File(path).existsSync()) {
        throw FileSystemException('Fichier introuvable.', path);
      }
    }

    final directory = await getTemporaryDirectory();
    final separator = Platform.pathSeparator;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final segments = <String>[];
    final temporaryFiles = <String>[];
    String? result;

    try {
      for (var index = 0; index < mediaPaths.length; index++) {
        final segmentPath =
            '${directory.path}${separator}reem_segment_${stamp}_$index.mp4';
        temporaryFiles.add(segmentPath);
        await _normalizeSegment(mediaPaths[index], segmentPath);
        segments.add(segmentPath);
      }

      if (segments.length == 1) {
        result = segments.first;
        temporaryFiles.remove(result);
        return result;
      }

      final listPath = '${directory.path}${separator}reem_concat_$stamp.txt';
      temporaryFiles.add(listPath);
      final buffer = StringBuffer();
      for (final segment in segments) {
        buffer.writeln("file '${segment.replaceAll("'", r"'\''")}'");
      }
      await File(listPath).writeAsString(buffer.toString(), flush: true);

      final outputPath =
          '${directory.path}${separator}reem_merged_$stamp.mp4';
      await _run([
        '-y',
        '-f',
        'concat',
        '-safe',
        '0',
        '-i',
        listPath,
        '-c',
        'copy',
        '-movflags',
        '+faststart',
        outputPath,
      ], outputPath);
      result = outputPath;
      return outputPath;
    } finally {
      for (final path in temporaryFiles) {
        try {
          final file = File(path);
          if (file.existsSync()) await file.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _normalizeSegment(String inputPath, String outputPath) async {
    final video = 'scale=$_width:$_height:force_original_aspect_ratio=decrease,'
        'pad=$_width:$_height:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p';
    const audio = 'aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo';
    const silence = 'anullsrc=r=44100:cl=stereo';
    final arguments = <String>['-y'];

    if (_isImage(inputPath)) {
      arguments.addAll([
        '-loop',
        '1',
        '-t',
        '$_photoDurationSeconds',
        '-i',
        inputPath,
        '-filter_complex',
        '[0:v]$video[v];$silence,atrim=duration=$_photoDurationSeconds[a]',
        '-map',
        '[v]',
        '-map',
        '[a]',
        '-t',
        '$_photoDurationSeconds',
      ]);
    } else {
      final hasAudio = await _hasAudio(inputPath);
      arguments.addAll([
        '-i',
        inputPath,
        '-filter_complex',
        hasAudio
            ? '[0:v:0]$video[v];[0:a:0]$audio[a]'
            : '[0:v:0]$video[v];$silence[a]',
        '-map',
        '[v]',
        '-map',
        '[a]',
      ]);
      if (!hasAudio) {
        // Le silence est infini : on borne la sortie à la durée de la vidéo.
        try {
          final duration = await getDuration(inputPath);
          arguments.addAll(['-t', (duration.inMilliseconds / 1000).toStringAsFixed(3)]);
        } catch (_) {
          arguments.add('-shortest');
        }
      }
    }

    arguments.addAll([
      '-c:v',
      'mpeg4',
      '-b:v',
      '1000k',
      '-maxrate',
      '1200k',
      '-bufsize',
      '2400k',
      '-c:a',
      'aac',
      '-b:a',
      '96k',
      '-ar',
      '44100',
      '-ac',
      '2',
      '-movflags',
      '+faststart',
      outputPath,
    ]);
    await _run(arguments, outputPath);
  }

  // ---------------------------------------------------------------------------
  // RENDU FINAL : coupe, recadrage, filtre, son
  // ---------------------------------------------------------------------------

  /// [cropFill] : false = la vidéo entière est visible (bandes noires si besoin),
  /// true = la vidéo remplit l'écran 9:16 et dépasse (recadrage).
  /// [zoom] (1 à 4) et [panX]/[panY] (-1 à 1) règlent le cadrage quand
  /// [cropFill] est vrai ; 0 = centré.
  Future<String> renderVideo({
    required String inputPath,
    required double startMilliseconds,
    required double endMilliseconds,
    required bool muteOriginal,
    required String filterName,
    String? musicPath,
    bool cropFill = false,
    double zoom = 1.0,
    double panX = 0.0,
    double panY = 0.0,
  }) async {
    if (!File(inputPath).existsSync()) {
      throw FileSystemException('Vidéo introuvable.', inputPath);
    }

    final durationSeconds = (endMilliseconds - startMilliseconds) / 1000;
    if (durationSeconds <= 0) {
      throw ArgumentError('La durée sélectionnée est invalide.');
    }

    if (musicPath != null && !File(musicPath).existsSync()) {
      throw FileSystemException('Fichier audio introuvable.', musicPath);
    }

    final directory = await getTemporaryDirectory();
    final outputPath =
        '${directory.path}${Platform.pathSeparator}reem_video_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final arguments = <String>[
      '-y',
      '-ss',
      (startMilliseconds / 1000).toStringAsFixed(3),
      '-i',
      inputPath,
    ];

    if (musicPath != null) {
      arguments.addAll(['-stream_loop', '-1', '-i', musicPath]);
    }

    arguments.addAll([
      '-t',
      durationSeconds.toStringAsFixed(3),
      '-map',
      '0:v:0',
    ]);

    if (musicPath != null) {
      arguments.addAll(['-map', '1:a:0']);
    } else if (!muteOriginal) {
      arguments.addAll(['-map', '0:a?']);
    }

    final videoFilter = switch (filterName) {
      'Gris' => 'hue=s=0',
      'Sépia' || 'Vintage' =>
        'colorchannelmixer=.393:.769:.189:0:.349:.686:.168:0:.272:.534:.131:0',
      'Froid' => 'colorbalance=rs=-0.1:bs=0.1',
      'Chaud' => 'colorbalance=rs=0.1:bs=-0.1',
      _ => null,
    };
    final filters = <String>[];
    if (cropFill) {
      final z = zoom.clamp(1.0, 4.0).toStringAsFixed(3);
      final px = panX.clamp(-1.0, 1.0).toStringAsFixed(3);
      final py = panY.clamp(-1.0, 1.0).toStringAsFixed(3);
      filters.addAll([
        'scale=$_width:$_height:force_original_aspect_ratio=increase',
        'scale=trunc(iw*$z/2)*2:trunc(ih*$z/2)*2',
        'crop=$_width:$_height:(iw-$_width)/2*(1+($px)):(ih-$_height)/2*(1+($py))',
      ]);
    } else {
      filters.addAll([
        'scale=$_width:$_height:force_original_aspect_ratio=decrease',
        'pad=$_width:$_height:(ow-iw)/2:(oh-ih)/2',
      ]);
    }
    filters.add('setsar=1');
    if (videoFilter != null) filters.add(videoFilter);
    filters.add('format=yuv420p');
    arguments.addAll([
      '-vf',
      filters.join(','),
      '-c:v',
      'mpeg4',
      '-b:v',
      '1000k',
      '-maxrate',
      '1200k',
      '-bufsize',
      '2400k',
    ]);

    if (musicPath != null || !muteOriginal) {
      arguments.addAll(['-c:a', 'aac', '-b:a', '96k']);
    } else {
      arguments.add('-an');
    }

    arguments.addAll(['-movflags', '+faststart', outputPath]);
    await _run(arguments, outputPath);
    return outputPath;
  }

  // ---------------------------------------------------------------------------
  // LIGNE DE MONTAGE : plusieurs vidéos / photos, chacune coupée à sa durée
  // ---------------------------------------------------------------------------

  static bool isImagePath(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return false;
    return _imageExtensions.contains(path.substring(dot + 1).toLowerCase());
  }

  /// Largeur / hauteur d'un média (null si on ne peut pas la lire).
  Future<double?> aspectRatio(String path) async {
    try {
      final session = await FFprobeKit.getMediaInformation(path);
      final streams = session.getMediaInformation()?.getStreams() ?? const [];
      for (final stream in streams) {
        if (stream.getType() == 'video') {
          final w = stream.getWidth();
          final h = stream.getHeight();
          if (w != null && h != null && w > 0 && h > 0) return w / h;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Petite image de la vidéo (pour la ligne de montage). Une photo est sa propre vignette.
  Future<String?> thumbnail(String path) async {
    if (isImagePath(path)) return path;
    try {
      final directory = await getTemporaryDirectory();
      final out =
          '${directory.path}${Platform.pathSeparator}reem_thumb_${DateTime.now().microsecondsSinceEpoch}.jpg';
      await _run(['-y', '-ss', '0.3', '-i', path, '-frames:v', '1', '-vf', 'scale=-2:200', out], out);
      return out;
    } catch (_) {
      try {
        final directory = await getTemporaryDirectory();
        final out =
            '${directory.path}${Platform.pathSeparator}reem_thumb_${DateTime.now().microsecondsSinceEpoch}.jpg';
        await _run(['-y', '-i', path, '-frames:v', '1', '-vf', 'scale=-2:200', out], out);
        return out;
      } catch (_) {
        return null;
      }
    }
  }

  /// Images réparties sur toute la durée de la vidéo, pour la ligne de montage large.
  Future<List<String>> filmstrip(String path, double durationMs, int count) async {
    if (isImagePath(path) || durationMs <= 0 || count <= 0) return const [];
    try {
      final directory = await getTemporaryDirectory();
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final sep = Platform.pathSeparator;
      final pattern = '${directory.path}${sep}reem_strip_${stamp}_%02d.jpg';
      final fps = (count / (durationMs / 1000)).toStringAsFixed(4);
      final session = await FFmpegKit.executeWithArguments([
        '-y', '-i', path, '-vf', 'fps=$fps,scale=-2:120', '-frames:v', '$count', '-q:v', '6', pattern,
      ]);
      await session.getReturnCode();
      final files = <String>[];
      for (var i = 1; i <= count; i++) {
        final f = '${directory.path}${sep}reem_strip_${stamp}_${i.toString().padLeft(2, '0')}.jpg';
        if (File(f).existsSync() && File(f).lengthSync() > 0) files.add(f);
      }
      return files;
    } catch (_) {
      return const [];
    }
  }

  /// Assemble les morceaux dans l'ordre : chacun est coupé, recadré et filtré,
  /// puis tout est collé bout à bout. La musique (facultative) remplace le son.
  // atempo n'accepte que 0,5 à 2 : on enchaîne deux filtres pour 0,3x et 3x
  String _atempoChain(double speed) {
    final parts = <String>[];
    var remaining = speed;
    while (remaining > 2.0) {
      parts.add('atempo=2.0');
      remaining /= 2.0;
    }
    while (remaining < 0.5) {
      parts.add('atempo=0.5');
      remaining /= 0.5;
    }
    parts.add('atempo=${remaining.toStringAsFixed(4)}');
    return parts.join(',');
  }

  Future<String> renderTimeline({
    required List<ClipSpec> clips,
    required bool muteOriginal,
    ReemFilter? filter,
    String? musicPath,
    bool cropFill = false,
    double zoom = 1.0,
    double panX = 0.0,
    double panY = 0.0,
    double originalVolume = 1.0,
    double musicVolume = 1.0,
    double musicStartMs = 0,
    String voice = '',
  }) async {
    if (clips.isEmpty) throw ArgumentError('Ajoute au moins une vidéo ou une photo.');
    final ov = originalVolume.clamp(0.0, 1.0).toDouble();
    final mv = musicVolume.clamp(0.0, 1.0).toDouble();
    muteOriginal = muteOriginal || ov <= 0;
    for (final clip in clips) {
      if (!File(clip.path).existsSync()) throw FileSystemException('Fichier introuvable.', clip.path);
      if (clip.durationMs <= 0) throw ArgumentError('Une durée sélectionnée est invalide.');
    }
    if (musicPath != null && !File(musicPath).existsSync()) {
      throw FileSystemException('Fichier audio introuvable.', musicPath);
    }

    final directory = await getTemporaryDirectory();
    final separator = Platform.pathSeparator;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final temporary = <String>[];
    final segments = <String>[];

    final videoFilters = <String>[];
    if (cropFill) {
      final z = zoom.clamp(1.0, 4.0).toStringAsFixed(3);
      final px = panX.clamp(-1.0, 1.0).toStringAsFixed(3);
      final py = panY.clamp(-1.0, 1.0).toStringAsFixed(3);
      videoFilters.addAll([
        'scale=$_width:$_height:force_original_aspect_ratio=increase',
        'scale=trunc(iw*$z/2)*2:trunc(ih*$z/2)*2',
        'crop=$_width:$_height:(iw-$_width)/2*(1+($px)):(ih-$_height)/2*(1+($py))',
      ]);
    } else {
      videoFilters.addAll([
        'scale=$_width:$_height:force_original_aspect_ratio=decrease',
        'pad=$_width:$_height:(ow-iw)/2:(oh-ih)/2',
      ]);
    }
    videoFilters.add('setsar=1');
    final look = filter?.ffmpeg;
    if (look != null) videoFilters.add(look);
    videoFilters.addAll(['fps=30', 'format=yuv420p']);
    final vf = videoFilters.join(',');

    // Sans musique, le volume du son d'origine s'applique directement ; avec musique, il est réglé au mixage
    final audioFormat = 'aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo'
        '${musicPath == null && ov < 1.0 ? ',volume=${ov.toStringAsFixed(3)}' : ''}'
        '${voiceFilters[voice] == null ? '' : ',${voiceFilters[voice]}'}';
    const silence = 'anullsrc=r=44100:cl=stereo';

    String? result;
    try {
      for (var i = 0; i < clips.length; i++) {
        final clip = clips[i];
        final seconds = (clip.durationMs / 1000).toStringAsFixed(3);
        final speed = clip.isImage ? 1.0 : clip.speed.clamp(0.3, 3.0).toDouble();
        final outSeconds = (clip.outMs / 1000).toStringAsFixed(3);
        final segment = '${directory.path}${separator}reem_clip_${stamp}_$i.mp4';
        temporary.add(segment);

        final args = <String>['-y'];
        late final String graph;
        if (clip.isImage) {
          args.addAll(['-loop', '1', '-t', seconds, '-i', clip.path]);
          graph = '[0:v]$vf[v];$silence,atrim=duration=$outSeconds[a]';
        } else {
          args.addAll(['-ss', (clip.startMs / 1000).toStringAsFixed(3), '-t', seconds, '-i', clip.path]);
          final useOriginal = !muteOriginal && await _hasAudio(clip.path);
          final vSpeed = speed == 1.0 ? '' : 'setpts=PTS/${speed.toStringAsFixed(4)},';
          final aSpeed = speed == 1.0 ? '' : ',${_atempoChain(speed)}';
          graph = useOriginal
              ? '[0:v:0]$vSpeed$vf[v];[0:a:0]$audioFormat$aSpeed[a]'
              : '[0:v:0]$vSpeed$vf[v];$silence,atrim=duration=$outSeconds[a]';
        }
        args.addAll([
          '-filter_complex', graph,
          '-map', '[v]',
          '-map', '[a]',
          '-t', outSeconds,
          '-c:v', 'mpeg4',
          '-b:v', '1000k',
          '-maxrate', '1200k',
          '-bufsize', '2400k',
          '-c:a', 'aac',
          '-b:a', '96k',
          '-ar', '44100',
          '-ac', '2',
          '-movflags', '+faststart',
          segment,
        ]);
        await _run(args, segment);
        segments.add(segment);
      }

      String merged;
      if (segments.length == 1) {
        merged = segments.first;
        temporary.remove(merged);
      } else {
        final listPath = '${directory.path}${separator}reem_list_$stamp.txt';
        temporary.add(listPath);
        final buffer = StringBuffer();
        for (final segment in segments) {
          buffer.writeln("file '${segment.replaceAll("'", r"'\''")}'");
        }
        await File(listPath).writeAsString(buffer.toString(), flush: true);
        merged = '${directory.path}${separator}reem_timeline_$stamp.mp4';
        await _run([
          '-y', '-f', 'concat', '-safe', '0', '-i', listPath,
          '-c', 'copy', '-movflags', '+faststart', merged,
        ], merged);
      }

      if (musicPath == null) {
        result = merged;
        return merged;
      }

      final withMusic = '${directory.path}${separator}reem_final_$stamp.mp4';
      final mvText = mv.toStringAsFixed(3);
      final mixGraph = muteOriginal
          // Seule la musique est audible
          ? '[1:a]aresample=44100,volume=$mvText[a]'
          // Son d'origine + musique, chacun à son volume
          : '[0:a]volume=${ov.toStringAsFixed(3)}[a0];[1:a]aresample=44100,volume=$mvText[a1];'
              '[a0][a1]amix=inputs=2:duration=first:dropout_transition=0:normalize=0,alimiter=limit=0.95[a]';
      await _run([
        '-y', '-i', merged,
        '-stream_loop', '-1',
        // REEM MUSIC : la musique démarre au passage choisi
        if (musicStartMs > 0) ...['-ss', (musicStartMs / 1000).toStringAsFixed(3)],
        '-i', musicPath,
        '-filter_complex', mixGraph,
        '-map', '0:v:0', '-map', '[a]',
        '-c:v', 'copy', '-c:a', 'aac', '-b:a', '160k',
        '-shortest', '-movflags', '+faststart', withMusic,
      ], withMusic);
      try {
        File(merged).deleteSync();
      } catch (_) {}
      result = withMusic;
      return withMusic;
    } finally {
      for (final path in temporary) {
        try {
          final file = File(path);
          if (file.existsSync() && path != result) file.deleteSync();
        } catch (_) {}
      }
    }
  }

  /// Incruste les textes et stickers (image transparente) dans la vidéo finale.
  Future<String> burnOverlay(String video, List<int> png) async {
    final image = File('$video.png');
    await image.writeAsBytes(png);
    final out = '$video.sticker.mp4';
    await _run(['-y', '-i', video, '-i', image.path, '-filter_complex', '[1:v]scale=720:1280[o];[0:v][o]overlay=0:0', '-c:v', 'libx264', '-preset', 'veryfast', '-pix_fmt', 'yuv420p', '-c:a', 'copy', out], out);
    return out;
  }

  Future<void> _run(List<String> arguments, String outputPath) async {
    final session = await FFmpegKit.executeWithArguments(arguments);
    final returnCode = await session.getReturnCode();

    if (ReturnCode.isSuccess(returnCode) &&
        File(outputPath).existsSync() &&
        File(outputPath).lengthSync() > 0) {
      return;
    }

    final logs = await session.getOutput();
    throw Exception('Échec de préparation de la vidéo : ${logs ?? 'erreur inconnue'}');
  }
}
/// Effets de voix (mêmes réglages que sur le serveur).
const voiceFilters = <String, String>{
  'baby': 'asetrate=61740,aresample=44100,atempo=0.714286',
  'deep': 'asetrate=33075,aresample=44100,atempo=1.333333',
  'robot': "afftfilt=real='hypot(re,im)*sin(0)':imag='hypot(re,im)*cos(0)':win_size=512:overlap=0.75",
  'echo': 'aecho=0.8:0.85:120:0.4',
};
