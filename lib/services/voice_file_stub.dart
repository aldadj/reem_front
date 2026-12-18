import 'package:http/http.dart' as http;

/// Web : l'enregistrement est une adresse blob:, on la relit avec une requête locale.
Future<List<int>> readRecordedBytes(String path) => http.readBytes(Uri.parse(path));
