import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:background_downloader/background_downloader.dart';
import 'package:path_provider/path_provider.dart';

import 'native_background_upload_stub.dart' show NativeUploadResult, NativeUploadEvent, NativeUploadEventHandler;

export 'native_background_upload_stub.dart' show NativeUploadResult, NativeUploadEvent, NativeUploadEventHandler;

class NativeBackgroundUpload {
  static const String _group = 'reem_publications';
  static StreamSubscription<TaskUpdate>? _updates;
  static NativeUploadEventHandler? _onEvent;
  static final Map<String, Completer<TaskStatusUpdate>> _completions = {};
  static final Map<String, void Function(double)> _progressCallbacks = {};

  static Future<void> init(NativeUploadEventHandler onEvent) async {
    if (_updates != null) return;
    _onEvent = onEvent;
    _updates = FileDownloader().updates.listen(_handleUpdate);
    try {
      await FileDownloader().start();
      final records = await FileDownloader().database.allRecords(group: _group);
      final active = records.where((record) =>
        record.status == TaskStatus.enqueued ||
        record.status == TaskStatus.running ||
        record.status == TaskStatus.waitingToRetry ||
        record.status == TaskStatus.paused,
      ).toList()..sort((a, b) => a.task.creationTime.compareTo(b.task.creationTime));
      if (active.isNotEmpty) {
        final record = active.last;
        _onEvent?.call(NativeUploadEvent(kind: _kind(record.task.metaData), progress: record.progress));
      }
    } catch (_) {}
  }

  static String _kind(String metadata) => metadata.startsWith('story') ? 'story' : 'video';

  static void _handleUpdate(TaskUpdate update) {
    if (update.task.group != _group) return;
    final id = update.task.taskId;
    final completion = _completions[id];
    if (update is TaskProgressUpdate) {
      final callback = _progressCallbacks[id];
      if (callback != null) {
        callback(update.progress);
      } else {
        _onEvent?.call(NativeUploadEvent(kind: _kind(update.task.metaData), progress: update.progress));
      }
      return;
    }
    if (update is! TaskStatusUpdate || !update.status.isFinalState) return;
    if (completion != null) {
      if (!completion.isCompleted) completion.complete(update);
    } else {
      _onEvent?.call(NativeUploadEvent(kind: _kind(update.task.metaData), result: _result(update)));
    }
  }

  static NativeUploadResult _result(TaskStatusUpdate update) {
    final status = update.responseStatusCode;
    final success = update.status == TaskStatus.complete && status != null && status >= 200 && status < 300;
    return NativeUploadResult(
      success: success,
      statusCode: status,
      body: update.responseBody,
      error: update.responseBody ?? update.exception?.description,
    );
  }

  static Future<NativeUploadResult> upload({
    required String sourcePath,
    required Uint8List? bytes,
    required String fileName,
    required String endpoint,
    required String fileField,
    required String kind,
    required String token,
    required Map<String, String> fields,
    required void Function(double) onProgress,
  }) async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory('${support.path}${Platform.pathSeparator}reem_uploads');
    await directory.create(recursive: true);
    final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final id = 'reem_${DateTime.now().microsecondsSinceEpoch}';
    final storedName = '${id}_$safeName';
    final file = File('${directory.path}${Platform.pathSeparator}$storedName');
    if (bytes != null) {
      await file.writeAsBytes(bytes, flush: true);
    } else {
      final source = File(sourcePath);
      if (!await source.exists()) throw StateError('Le fichier de publication est introuvable.');
      await source.copy(file.path);
    }

    final task = UploadTask(
      taskId: id,
      url: endpoint,
      filename: storedName,
      directory: 'reem_uploads',
      baseDirectory: BaseDirectory.applicationSupport,
      fileField: fileField,
      mimeType: _mime(safeName),
      httpRequestMethod: 'POST',
      headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'},
      fields: fields,
      group: _group,
      metaData: kind,
      updates: Updates.statusAndProgress,
      retries: 3,
    );
    final completion = Completer<TaskStatusUpdate>();
    _completions[id] = completion;
    _progressCallbacks[id] = onProgress;
    try {
      if (!await FileDownloader().enqueue(task)) throw StateError('Le transfert de la publication n’a pas pu démarrer.');
      return _result(await completion.future);
    } finally {
      _completions.remove(id);
      _progressCallbacks.remove(id);
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  static String _mime(String name) {
    final extension = name.split('.').last.toLowerCase();
    return switch (extension) {
      'mov' => 'video/quicktime',
      'webm' => 'video/webm',
      'm4v' => 'video/x-m4v',
      'avi' => 'video/x-msvideo',
      'mkv' => 'video/x-matroska',
      '3gp' => 'video/3gpp',
      _ => 'video/mp4',
    };
  }
}
