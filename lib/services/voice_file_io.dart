import 'dart:io';

/// Mobile / PC : l'enregistrement est un fichier temporaire.
Future<List<int>> readRecordedBytes(String path) async {
  final f = File(path);
  final bytes = await f.readAsBytes();
  try {
    await f.delete();
  } catch (_) {}
  return bytes;
}
