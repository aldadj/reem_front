/// Nombre de vues d'une vidéo (réponse du serveur : `views_count`).
int viewsOf(Map video) => int.tryParse('${video['views_count'] ?? 0}') ?? 0;

/// 950 → « 950 », 1 250 → « 1,2 k », 3 400 000 → « 3,4 M ».
String compactViews(int value) {
  if (value < 1000) return '$value';
  if (value < 1000000) {
    final k = value / 1000;
    return '${k >= 100 ? k.round().toString() : k.toStringAsFixed(1).replaceAll('.0', '').replaceAll('.', ',')} k';
  }
  final m = value / 1000000;
  return '${m >= 100 ? m.round().toString() : m.toStringAsFixed(1).replaceAll('.0', '').replaceAll('.', ',')} M';
}
