import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

/// Liens REEM partagés (https://reem-front.pages.dev/?v=ID) :
///  - site web : l'identifiant est lu dans l'adresse de la page ;
///  - appli Android : le lien partagé ouvre l'appli (si elle est installée) et on reçoit l'adresse ici.
class DeepLinkService {
  DeepLinkService._();

  /// Dernière vidéo demandée par un lien (null = aucune)
  static final ValueNotifier<int?> videoId = ValueNotifier<int?>(null);
  static final ValueNotifier<int?> seriesId = ValueNotifier<int?>(null);
  static bool _started = false;

  static int? _idFrom(Uri? uri) {
    if (uri == null) return null;
    final fromQuery = int.tryParse(uri.queryParameters['v'] ?? '');
    if (fromQuery != null) return fromQuery;
    final segments = uri.pathSegments;
    final at = segments.indexOf('v');
    if (at >= 0 && at + 1 < segments.length) return int.tryParse(segments[at + 1]);
    return null;
  }

  static int? _seriesIdFrom(Uri? uri) => uri == null ? null : int.tryParse(uri.queryParameters['series'] ?? '');

  static Future<void> start() async {
    if (_started) return;
    _started = true;
    final fromPage = _idFrom(Uri.base);
    if (fromPage != null) videoId.value = fromPage;
    final pageSeries = _seriesIdFrom(Uri.base);
    if (pageSeries != null) seriesId.value = pageSeries;
    if (kIsWeb) return;
    try {
      final links = AppLinks();
      final first = await links.getInitialLink();
      final firstId = _idFrom(first);
      if (firstId != null) videoId.value = firstId;
      final firstSeries = _seriesIdFrom(first);
      if (firstSeries != null) seriesId.value = firstSeries;
      links.uriLinkStream.listen((uri) {
        final id = _idFrom(uri);
        if (id != null) videoId.value = id;
        final series = _seriesIdFrom(uri);
        if (series != null) seriesId.value = series;
      });
    } catch (_) {}
  }
}
