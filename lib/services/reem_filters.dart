import 'package:flutter/material.dart';

/// Un filtre de couleur. Les mêmes réglages servent à l'aperçu (matrice de couleurs)
/// et au rendu final (chaîne de filtres ffmpeg), pour que le résultat ressemble à ce qu'on voit.
class ReemFilter {
  const ReemFilter(
    this.name,
    this.group, {
    this.sat = 1.0,
    this.contrast = 1.0,
    this.brightness = 0.0,
    this.r = 1.0,
    this.g = 1.0,
    this.b = 1.0,
    this.fade = 0.0,
    this.sepia = false,
    this.vignette = false,
    this.grain = 0,
    this.sepiaMix = 1.0,
  });

  final String name;
  final String group;
  final double sat; // saturation : 0 = noir et blanc, 1 = normale
  final double contrast; // 1 = normal
  final double brightness; // -0.3 .. 0.3
  final double r, g, b; // dominante de couleur (1 = neutre)
  final double fade; // noirs relevés (effet délavé), 0 .. 0.3
  final bool sepia;
  final bool vignette; // bords assombris (rendu final)
  final int grain; // grain de pellicule (rendu final)
  final double sepiaMix; // 0..1 : part de sépia quand `sepia` est vrai (1 = sépia complète)

  bool get isNone =>
      sat == 1 && contrast == 1 && brightness == 0 && r == 1 && g == 1 && b == 1 && fade == 0 && !sepia && !vignette && grain == 0;

  /// Matrice 4x5 (20 valeurs, décalages sur 0..255) ; null si aucun filtre.
  /// Sert à l'aperçu natif (`ColorFilter.matrix`) et à l'aperçu web (filtre SVG sur la vidéo).
  List<double>? get matrix {
    if (isNone) return null;

    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    final s = sat;
    List<double> row0, row1, row2;
    if (sepia) {
      final m = sepiaMix.clamp(0.0, 1.0);
      double l(double id, double sp) => id + (sp - id) * m;
      row0 = [l(1, 0.393), l(0, 0.769), l(0, 0.189)];
      row1 = [l(0, 0.349), l(1, 0.686), l(0, 0.168)];
      row2 = [l(0, 0.272), l(0, 0.534), l(1, 0.131)];
    } else {
      row0 = [lr * (1 - s) + s, lg * (1 - s), lb * (1 - s)];
      row1 = [lr * (1 - s), lg * (1 - s) + s, lb * (1 - s)];
      row2 = [lr * (1 - s), lg * (1 - s), lb * (1 - s) + s];
    }
    final k = contrast * (1 - fade);
    final offset = ((0.5 * (1 - contrast) + brightness) * (1 - fade) + fade) * 255;

    List<double> scaled(List<double> row, double mult) => [for (final v in row) v * mult * k];
    final a = scaled(row0, r);
    final bb = scaled(row1, g);
    final c = scaled(row2, b);

    return [
      a[0], a[1], a[2], 0, offset,
      bb[0], bb[1], bb[2], 0, offset,
      c[0], c[1], c[2], 0, offset,
      0, 0, 0, 1, 0,
    ];
  }

  /// Matrice pour `ColorFilter.matrix` (aperçu en direct).
  ColorFilter get colorFilter {
    final m = matrix;
    if (m == null) return const ColorFilter.mode(Colors.transparent, BlendMode.dst);
    return ColorFilter.matrix(m);
  }

  /// Même filtre à une intensité t (0 = image d'origine, 1 = filtre complet, jusqu'à 1.2 pour l'accentuer).
  /// L'aperçu (matrix / colorFilter) et l'export (ffmpeg) de la copie renvoyée utilisent les mêmes valeurs.
  ReemFilter atIntensity(double t) {
    final k = t.clamp(0.0, 1.2);
    if (k == 1.0) return this;
    double l1(double v) => 1 + (v - 1) * k;
    return ReemFilter(
      name,
      group,
      sat: l1(sat),
      contrast: l1(contrast),
      brightness: brightness * k,
      r: l1(r),
      g: l1(g),
      b: l1(b),
      fade: (fade * k).clamp(0.0, 0.3),
      sepia: sepia && k > 0.02,
      sepiaMix: sepia ? k.clamp(0.0, 1.0) : 1.0,
      vignette: vignette && k >= 0.15,
      grain: (grain * k).round(),
    );
  }

  /// Même filtre sans vignette ni grain (ils sont alors gérés à part par ReemLook, pour ne pas être appliqués deux fois).
  ReemFilter withoutTexture() => ReemFilter(
        name,
        group,
        sat: sat,
        contrast: contrast,
        brightness: brightness,
        r: r,
        g: g,
        b: b,
        fade: fade,
        sepia: sepia,
        sepiaMix: sepiaMix,
      );

  /// Chaîne de filtres ffmpeg (null = aucun).
  String? get ffmpeg {
    if (isNone) return null;
    final parts = <String>[];
    if (sepia) {
      final m = sepiaMix.clamp(0.0, 1.0);
      String l(double id, double sp) => (id + (sp - id) * m).toStringAsFixed(3);
      parts.add('colorchannelmixer=${l(1, .393)}:${l(0, .769)}:${l(0, .189)}:0:${l(0, .349)}:${l(1, .686)}:${l(0, .168)}:0:${l(0, .272)}:${l(0, .534)}:${l(1, .131)}:0');
    }
    if (!sepia && (sat != 1 || contrast != 1 || brightness != 0)) {
      parts.add(
        'eq=contrast=${contrast.toStringAsFixed(3)}:brightness=${brightness.toStringAsFixed(3)}:saturation=${sat.toStringAsFixed(3)}',
      );
    } else if (sepia && (contrast != 1 || brightness != 0)) {
      parts.add('eq=contrast=${contrast.toStringAsFixed(3)}:brightness=${brightness.toStringAsFixed(3)}');
    }
    if (r != 1 || g != 1 || b != 1) {
      parts.add('colorchannelmixer=rr=${r.toStringAsFixed(3)}:gg=${g.toStringAsFixed(3)}:bb=${b.toStringAsFixed(3)}');
    }
    if (fade > 0) {
      parts.add("curves=all='0/${fade.toStringAsFixed(3)} 1/1'");
    }
    if (vignette) parts.add('vignette=PI/5');
    if (grain > 0) parts.add('noise=alls=$grain:allf=t');
    return parts.isEmpty ? null : parts.join(',');
  }
}

/// Catalogue de filtres, classés comme dans CapCut.
class ReemFilters {
  ReemFilters._();

  static const List<String> groups = [
    'REEM',
    'Populaires',
    'Portrait',
    'Cinéma',
    'Rétro',
    'Noir & blanc',
    'Ambiance',
  ];

  static const List<ReemFilter> all = [
    // --- Populaires ---
    ReemFilter('Original', 'Populaires'),
    ReemFilter('Éclatant', 'Populaires', sat: 1.35, contrast: 1.1),
    ReemFilter('Brillant', 'Populaires', brightness: 0.06, contrast: 1.08, sat: 1.15),
    ReemFilter('Cinéma', 'Populaires', contrast: 1.15, sat: 0.9, r: 1.05, b: 0.95, vignette: true),
    ReemFilter('Film', 'Populaires', contrast: 1.08, sat: 0.85, fade: 0.06, r: 1.04, b: 0.94, grain: 8),
    ReemFilter('Doux', 'Populaires', contrast: 0.9, brightness: 0.04, sat: 0.95, fade: 0.04),
    ReemFilter('Éclat', 'Populaires', brightness: 0.1, contrast: 1.05, sat: 1.1),
    ReemFilter('HDR', 'Populaires', contrast: 1.35, sat: 1.3, brightness: 0.02),
    ReemFilter('Intense', 'Populaires', contrast: 1.2, sat: 1.25),
    ReemFilter('Mat', 'Populaires', fade: 0.12, contrast: 0.9, sat: 0.9),

    // --- Portrait ---
    ReemFilter('Peau claire', 'Portrait', r: 1.06, b: 0.96, brightness: 0.04, sat: 1.05),
    ReemFilter('Rose', 'Portrait', r: 1.1, g: 0.95, b: 1.02, sat: 1.1),
    ReemFilter('Pêche', 'Portrait', r: 1.08, b: 0.9, brightness: 0.04),
    ReemFilter('Tendre', 'Portrait', fade: 0.08, brightness: 0.05, r: 1.04, sat: 0.9),
    ReemFilter('Lisse', 'Portrait', contrast: 0.88, brightness: 0.05),
    ReemFilter('Lumière', 'Portrait', brightness: 0.12, contrast: 0.95, sat: 1.05),

    // --- Cinéma ---
    ReemFilter('Teal & Orange', 'Cinéma', contrast: 1.15, sat: 1.2, r: 1.08, g: 0.98, b: 0.92),
    ReemFilter('Ciné bleu', 'Cinéma', r: 0.9, g: 0.98, b: 1.12, contrast: 1.12, vignette: true),
    ReemFilter('Ciné doré', 'Cinéma', r: 1.1, g: 1.03, b: 0.85, contrast: 1.1, vignette: true),
    ReemFilter('Nuit', 'Cinéma', brightness: -0.08, contrast: 1.2, r: 0.9, b: 1.15, sat: 0.9, vignette: true),
    ReemFilter('Dramatique', 'Cinéma', contrast: 1.3, sat: 0.8, brightness: -0.04, vignette: true),
    ReemFilter('Thriller', 'Cinéma', contrast: 1.25, sat: 0.6, g: 1.03, b: 1.05, vignette: true),

    // --- Rétro ---
    ReemFilter('Vintage', 'Rétro', r: 1.08, b: 0.82, fade: 0.1, sat: 0.8, grain: 10),
    ReemFilter('Polaroid', 'Rétro', r: 1.06, g: 1.02, b: 0.92, fade: 0.08, contrast: 0.95, brightness: 0.03, vignette: true),
    ReemFilter('Kodak', 'Rétro', r: 1.1, g: 1.02, b: 0.88, sat: 1.15, contrast: 1.05),
    ReemFilter('Fuji', 'Rétro', r: 0.96, g: 1.06, b: 1.04, sat: 1.1, contrast: 1.05),
    ReemFilter('Lomo', 'Rétro', contrast: 1.3, sat: 1.35, r: 1.05, vignette: true),
    ReemFilter('Années 70', 'Rétro', r: 1.12, b: 0.8, fade: 0.12, sat: 0.9),
    ReemFilter('Cassette', 'Rétro', fade: 0.15, sat: 0.75, g: 1.05, b: 1.02, grain: 14),
    ReemFilter('Sépia', 'Rétro', sepia: true),

    // --- Noir & blanc ---
    ReemFilter('Noir & blanc', 'Noir & blanc', sat: 0),
    ReemFilter('Noir intense', 'Noir & blanc', sat: 0, contrast: 1.3),
    ReemFilter('Argentique', 'Noir & blanc', sat: 0, contrast: 1.1, fade: 0.08, grain: 14),
    ReemFilter('Blanc doux', 'Noir & blanc', sat: 0, brightness: 0.08, contrast: 0.9),
    ReemFilter('Mono bleu', 'Noir & blanc', sat: 0, r: 0.9, b: 1.15),
    ReemFilter('Mono chaud', 'Noir & blanc', sat: 0, r: 1.1, b: 0.88),

    // --- Ambiance ---
    ReemFilter('Froid', 'Ambiance', r: 0.92, b: 1.1),
    ReemFilter('Chaud', 'Ambiance', r: 1.1, b: 0.9),
    ReemFilter('Coucher de soleil', 'Ambiance', r: 1.15, g: 0.98, b: 0.82, sat: 1.2, brightness: 0.02),
    ReemFilter('Océan', 'Ambiance', r: 0.85, b: 1.15, sat: 1.1),
    ReemFilter('Forêt', 'Ambiance', r: 0.92, g: 1.1, b: 0.9, sat: 1.1),
    ReemFilter('Matin', 'Ambiance', brightness: 0.06, r: 1.04, g: 1.02, b: 0.97, fade: 0.05, contrast: 0.95),
    ReemFilter('Soirée', 'Ambiance', r: 1.05, b: 1.1, brightness: -0.04, contrast: 1.1),
    ReemFilter('Hiver', 'Ambiance', r: 0.93, b: 1.1, brightness: 0.05, sat: 0.85),
    ReemFilter('Été', 'Ambiance', sat: 1.3, r: 1.06, g: 1.03, brightness: 0.03, contrast: 1.05),
    ReemFilter('Automne', 'Ambiance', r: 1.12, b: 0.82, sat: 1.1),
    ReemFilter('Printemps', 'Ambiance', g: 1.06, r: 1.02, brightness: 0.05, sat: 1.2),
    ReemFilter('Pastel', 'Ambiance', fade: 0.14, brightness: 0.08, sat: 0.85, contrast: 0.85),
    ReemFilter('Néon', 'Ambiance', sat: 1.6, contrast: 1.25, r: 1.05, b: 1.12, brightness: -0.03),
    ReemFilter('Cyber', 'Ambiance', r: 1.1, g: 0.85, b: 1.2, contrast: 1.25, sat: 1.4),
    ReemFilter('Délavé', 'Ambiance', fade: 0.18, sat: 0.7, contrast: 0.9),
    ReemFilter('Contraste +', 'Ambiance', contrast: 1.25),
    ReemFilter('Vignette', 'Ambiance', vignette: true, contrast: 1.05),
    ReemFilter('Grain 35 mm', 'Ambiance', grain: 16, sat: 0.9, fade: 0.04),

    // --- REEM : la sélection principale de la caméra (ajoutée à la fin : les anciens numéros de filtre ne changent pas) ---
    ReemFilter('Naturel', 'REEM', sat: 1.05, contrast: 1.04, brightness: 0.02),
    ReemFilter('Vintage', 'REEM', r: 1.08, b: 0.84, fade: 0.1, sat: 0.82, grain: 8, vignette: true),
    ReemFilter('Cinématique', 'REEM', contrast: 1.18, sat: 0.88, r: 1.06, b: 0.94, vignette: true),
    ReemFilter('Chaud', 'REEM', r: 1.1, g: 1.02, b: 0.9),
    ReemFilter('Froid', 'REEM', r: 0.92, b: 1.1),
    ReemFilter('Noir et blanc', 'REEM', sat: 0, contrast: 1.1),
    ReemFilter('Sépia', 'REEM', sepia: true),
    ReemFilter('Éclatant', 'REEM', sat: 1.4, contrast: 1.1),
    ReemFilter('Doux', 'REEM', contrast: 0.9, brightness: 0.04, fade: 0.05, sat: 0.95),
    ReemFilter('Contraste', 'REEM', contrast: 1.3),
    ReemFilter('Golden', 'REEM', r: 1.12, g: 1.05, b: 0.82, sat: 1.15, brightness: 0.03),
    ReemFilter('Sunset', 'REEM', r: 1.15, g: 0.96, b: 0.85, sat: 1.25),
    ReemFilter('Urban', 'REEM', contrast: 1.2, sat: 0.7, r: 0.97, b: 1.05, grain: 6),
    ReemFilter('Portrait', 'REEM', r: 1.05, b: 0.97, brightness: 0.05, contrast: 0.95, sat: 1.05, fade: 0.03),
  ];

  /// Numéros (dans `all`) de la sélection REEM, dans l'ordre demandé : Original, Naturel, Vintage… Portrait.
  static List<int> get featured => [
        0,
        for (var i = 0; i < all.length; i++)
          if (all[i].group == 'REEM') i,
      ];

  static List<ReemFilter> inGroup(String group) => all.where((f) => f.group == group).toList();
}
