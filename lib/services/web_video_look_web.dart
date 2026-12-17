
import 'dart:js_interop';

import 'package:web/web.dart' as web;

const String _svgNs = 'http://www.w3.org/2000/svg';

const String _identity =
    '1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 1 0';

void applyVideoLook(List<double>? matrix, {bool cameraOnly = false}) {
  try {
    final videos = <web.HTMLElement>[];
    final roots = <web.Node>[];

    _collect(web.document, videos, roots, cameraOnly: cameraOnly);

    if (videos.isEmpty) return;

    if (matrix == null) {
      for (final video in videos) {
        video.style.removeProperty('filter');
      }
      return;
    }

    final values = [
      for (var i = 0; i < 20; i++)
        (i % 5 == 4 ? matrix[i] / 255 : matrix[i])
            .toStringAsFixed(4),
    ].join(' ');

    for (final root in roots) {
      var node = _queryOne(root, '#reem-look-matrix');

      if (node == null) {
        final svg = web.document.createElementNS(_svgNs, 'svg');
        svg.setAttribute('width', '1');
        svg.setAttribute('height', '1');
        svg.setAttribute(
          'style',
          'position:fixed;left:-2px;top:-2px;width:1px;height:1px;opacity:0;pointer-events:none',
        );

        final filter =
            web.document.createElementNS(_svgNs, 'filter');

        filter.setAttribute('id', 'reem-look');
        filter.setAttribute(
          'color-interpolation-filters',
          'sRGB',
        );
        filter.setAttribute('x', '-100%');
        filter.setAttribute('y', '-100%');
        filter.setAttribute('width', '300%');
        filter.setAttribute('height', '300%');

        node = web.document.createElementNS(
          _svgNs,
          'feColorMatrix',
        );

        node.setAttribute('id', 'reem-look-matrix');
        node.setAttribute('type', 'matrix');
        node.setAttribute('values', _identity);

        filter.appendChild(node);
        svg.appendChild(filter);

        if (root.isA<web.Document>()) {
          final body = web.document.body;
          if (body != null) {
            body.appendChild(svg);
          }
        } else {
          root.appendChild(svg);
        }
      }

      node.setAttribute('values', values);
    }

    for (final video in videos) {
      video.style.setProperty('filter', 'url(#reem-look)');
    }
  } catch (_) {
    // Aperçu uniquement : le rendu final reste effectué par le serveur.
  }
}

web.Element? _queryOne(web.Node root, String selector) {
  if (root.isA<web.Document>()) {
    return (root as web.Document).querySelector(selector);
  }

  if (root.isA<web.Element>()) {
    return (root as web.Element).querySelector(selector);
  }

  if (root.isA<web.DocumentFragment>()) {
    return (root as web.DocumentFragment).querySelector(selector);
  }

  return null;
}

web.NodeList? _queryAll(web.Node root, String selector) {
  if (root.isA<web.Document>()) {
    return (root as web.Document).querySelectorAll(selector);
  }

  if (root.isA<web.Element>()) {
    return (root as web.Element).querySelectorAll(selector);
  }

  if (root.isA<web.DocumentFragment>()) {
    return (root as web.DocumentFragment).querySelectorAll(selector);
  }

  return null;
}

void _collect(
  web.Node root,
  List<web.HTMLElement> videos,
  List<web.Node> roots,
  {bool cameraOnly = false}
) {
  final foundVideos = _queryAll(root, 'video');

  if (foundVideos != null) {
    for (var i = 0; i < foundVideos.length; i++) {
      final element = foundVideos.item(i);

      if (element != null && element.isA<web.HTMLVideoElement>()) {
        final video = element as web.HTMLVideoElement;
        if (cameraOnly && video.srcObject == null) continue;
        videos.add(video);

        if (!roots.contains(root)) {
          roots.add(root);
        }
      }
    }
  }

  final elements = _queryAll(root, '*');

  if (elements == null) return;

  for (var i = 0; i < elements.length; i++) {
    final element = elements.item(i);

    if (element != null && element.isA<web.Element>()) {
      final shadowRoot = (element as web.Element).shadowRoot;

      if (shadowRoot != null) {
        _collect(shadowRoot, videos, roots, cameraOnly: cameraOnly);
      }
    }
  }
}
