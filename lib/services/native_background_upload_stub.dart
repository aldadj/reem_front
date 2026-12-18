import 'dart:typed_data';

class NativeUploadResult {
  const NativeUploadResult({required this.success, this.statusCode, this.body, this.error});
  final bool success;
  final int? statusCode;
  final String? body;
  final String? error;
}

class NativeUploadEvent {
  const NativeUploadEvent({required this.kind, this.progress, this.result});
  final String kind;
  final double? progress;
  final NativeUploadResult? result;
}

typedef NativeUploadEventHandler = void Function(NativeUploadEvent event);

class NativeBackgroundUpload {
  static Future<void> init(NativeUploadEventHandler onEvent) async {}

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
  }) async => throw UnsupportedError('Les transferts natifs ne sont pas disponibles sur le web.');
}
