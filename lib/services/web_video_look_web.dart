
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

    // Safari (iPhone) ignore les filtres SVG sur une vidéo : on utilise une approximation CSS
    final agent = web.window.navigator.userAgent;
    final apple = agent.contains('iPhone') || agent.contains('iPad') || (agent.contains('Safari') && !agent.contains('Chrome'));
    final css = apple ? _cssApproximation(matrix) : 'url(#reem-look)';
    for (final video in videos) {
      video.style.setProperty('filter', css);
    }
  } catch (_) {
    // Aperçu uniquement : le rendu final reste effectué par le serveur.
  }
}

String _cssApproximation(List<double> m) {
  List<double> out(double r, double g, double b) =>
      [for (var i = 0; i < 3; i++) m[i * 5] * r + m[i * 5 + 1] * g + m[i * 5 + 2] * b + m[i * 5 + 4]];
  double mean(List<double> c) => (c[0] + c[1] + c[2]) / 3;
  final gray = out(128, 128, 128);
  final brightness = (mean(gray) / 128).clamp(0.5, 1.6);
  final contrast = ((mean(out(192, 192, 192)) - mean(out(64, 64, 64))) / 128 / brightness).clamp(0.6, 1.6);
  var chroma = 0.0;
  for (var i = 0; i < 3; i++) {
    final c = out(i == 0 ? 192 : 64, i == 1 ? 192 : 64, i == 2 ? 192 : 64);
    chroma += (c[i] - (c[(i + 1) % 3] + c[(i + 2) % 3]) / 2) / 128;
  }
  final saturate = (chroma / 3).clamp(0.0, 2.0);
  final warmth = (gray[0] - gray[2]) / 255; // positif = chaud, négatif = froid
  final tint = (warmth.abs() * 2).clamp(0.0, 0.8);
  final cool = warmth < -0.02 ? ' hue-rotate(180deg)' : '';
  return 'saturate(${saturate.toStringAsFixed(2)}) sepia(${tint.toStringAsFixed(2)})$cool '
      'brightness(${brightness.toStringAsFixed(2)}) contrast(${contrast.toStringAsFixed(2)})';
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
