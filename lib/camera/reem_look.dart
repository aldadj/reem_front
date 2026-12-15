import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/reem_filters.dart';

/// Réglages « beauté / ajustements » : toutes les valeurs vont de -1 à 1 (0 = image d'origine), sauf `soften` de 0 à 1.
class ReemAdjust {
  const ReemAdjust({
    this.soften = 0,
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.temperature = 0,
    this.exposure = 0,
  });

  final double soften; // « Adoucir » : adoucissement global léger (ce n'est PAS un lissage ciblé du visage)
  final double brightness;
  final double contrast;
  final double saturation;
  final double temperature; // -1 froid … +1 chaud
  final double exposure;

  static const none = ReemAdjust();

  bool get isNone => soften == 0 && brightness == 0 && contrast == 0 && saturation == 0 && temperature == 0 && exposure == 0;

  ReemAdjust copyWith({double? soften, double? brightness, double? contrast, double? saturation, double? temperature, double? exposure}) =>
      ReemAdjust(
        soften: soften ?? this.soften,
        brightness: brightness ?? this.brightness,
        contrast: contrast ?? this.contrast,
        saturation: saturation ?? this.saturation,
        temperature: temperature ?? this.temperature,
        exposure: exposure ?? this.exposure,
      );

  /// Couleurs : exprimées comme un filtre ReemFilter, donc même calcul à l'aperçu et à l'export.
  ReemFilter get asFilter => ReemFilter(
        'Réglages',
        'REEM',
        sat: 1 + saturation,
        contrast: 1 + contrast * 0.5,
        brightness: brightness * 0.2 + exposure * 0.25,
        r: 1 + temperature * 0.12,
        b: 1 - temperature * 0.12,
      );

  Map<String, dynamic> toJson() => {
        'soften': soften,
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'temperature': temperature,
        'exposure': exposure,
      };

  static ReemAdjust fromJson(Map<String, dynamic>? j) {
    if (j == null) return none;
    double v(String k) => ((j[k] as num?)?.toDouble() ?? 0).clamp(-1.0, 1.0);
    return ReemAdjust(
      soften: v('soften').clamp(0.0, 1.0),
      brightness: v('brightness'),
      contrast: v('contrast'),
      saturation: v('saturation'),
      temperature: v('temperature'),
      exposure: v('exposure'),
    );
  }
}

/// Effets visuels, chacun de 0 (absent) à 1 (maximum). Seuls les effets réellement implémentés sont listés ici.
class ReemEffects {
  const ReemEffects({
    this.vignette = 0,
    this.grain = 0,
    this.blur = 0,
    this.clarity = 0,
    this.zoom = 0,
    this.lightWarm = 0,
    this.lightCool = 0,
  });

  final double vignette; // bords assombris
  final double grain; // grain de pellicule
  final double blur; // flou doux artistique
  final double clarity; // netteté / contraste local
  final double zoom; // zoom fixe jusqu'à ×1,3 (cadrage plus serré)
  final double lightWarm; // lumière chaude (teinte + éclaircie)
  final double lightCool; // lumière froide

  static const none = ReemEffects();

  bool get isNone => vignette == 0 && grain == 0 && blur == 0 && clarity == 0 && zoom == 0 && lightWarm == 0 && lightCool == 0;

  ReemEffects copyWith({double? vignette, double? grain, double? blur, double? clarity, double? zoom, double? lightWarm, double? lightCool}) =>
      ReemEffects(
        vignette: vignette ?? this.vignette,
        grain: grain ?? this.grain,
        blur: blur ?? this.blur,
        clarity: clarity ?? this.clarity,
        zoom: zoom ?? this.zoom,
        lightWarm: lightWarm ?? this.lightWarm,
        lightCool: lightCool ?? this.lightCool,
      );

  Map<String, dynamic> toJson() => {
        'vignette': vignette,
        'grain': grain,
        'blur': blur,
        'clarity': clarity,
        'zoom': zoom,
        'lightWarm': lightWarm,
        'lightCool': lightCool,
      };

  static ReemEffects fromJson(Map<String, dynamic>? j) {
    if (j == null) return none;
    double v(String k) => ((j[k] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0);
    return ReemEffects(
      vignette: v('vignette'),
      grain: v('grain'),
      blur: v('blur'),
      clarity: v('clarity'),
      zoom: v('zoom'),
      lightWarm: v('lightWarm'),
      lightCool: v('lightCool'),
    );
  }
}

/// Un « look » complet : filtre + intensité + effets + ajustements.
/// Une seule source de vérité : l'aperçu (matrix, vignette, grain, flou, zoom) et l'export (ffmpeg) sont calculés
/// à partir des mêmes valeurs. Ce qui n'est pas listé ici n'est pas disponible.
class ReemLook {
  const ReemLook({
    this.filterIndex = 0,
    this.intensity = 1.0,
    this.adjust = ReemAdjust.none,
    this.effects = ReemEffects.none,
  });

  final int filterIndex; // numéro dans ReemFilters.all
  final double intensity; // 0..1,2
  final ReemAdjust adjust;
  final ReemEffects effects;

  static const none = ReemLook();

  ReemFilter get _base {
    final all = ReemFilters.all;
    final i = (filterIndex >= 0 && filterIndex < all.length) ? filterIndex : 0;
    return all[i];
  }

  /// Filtre de couleur à l'intensité choisie, sans vignette ni grain (traités plus bas).
  ReemFilter get _filter => _base.atIntensity(intensity).withoutTexture();

  ReemFilter get _lightFilter {
    final w = effects.lightWarm, c = effects.lightCool;
    return ReemFilter('Lumière', 'REEM',
        r: 1 + 0.12 * w - 0.08 * c, g: 1 + 0.02 * w, b: 1 - 0.1 * w + 0.12 * c, brightness: 0.03 * math.max(w, c));
  }

  bool get isNone => _base.isNone && adjust.isNone && effects.isNone;

  // ── Valeurs d'aperçu ──────────────────────────────────────────────────────

  /// Vignette 0..1 (celle du filtre à son intensité, ou celle de l'effet si plus forte).
  double get vignetteStrength => math.max(_base.vignette ? intensity.clamp(0.0, 1.0) * 0.8 : 0.0, effects.vignette);

  /// Grain 0..1.
  double get grainStrength => math.max((_base.grain * intensity.clamp(0.0, 1.2)) / 20.0, effects.grain).clamp(0.0, 1.0);

  /// Rayon de flou d'aperçu (pixels logiques) : flou artistique + adoucissement.
  double get blurSigma => (effects.blur * 3.0 + adjust.soften * 1.5);

  /// Zoom d'aperçu (1 = aucun).
  double get zoomScale => 1.0 + 0.3 * effects.zoom;

  static List<double> _mul(List<double> a, List<double> b) {
    // a et b : matrices 4x5 (couleur affine). Résultat : b appliquée en premier, puis a.
    final out = List<double>.filled(20, 0);
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 5; c++) {
        var v = 0.0;
        for (var k = 0; k < 4; k++) {
          v += a[r * 5 + k] * b[k * 5 + c];
        }
        if (c == 4) v += a[r * 5 + 4];
        out[r * 5 + c] = v;
      }
    }
    return out;
  }

  static const List<double> _identity = [
    1, 0, 0, 0, 0, //
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 1, 0,
  ];

  /// Matrice de couleur de tout le look (filtre, ajustements, lumière). null = aucune modification de couleur.
  List<double>? get matrix {
    var m = _filter.matrix ?? _identity;
    final adj = adjust.asFilter.matrix;
    if (adj != null) m = _mul(adj, m);
    final light = _lightFilter.matrix;
    if (effects.lightWarm > 0 || effects.lightCool > 0) {
      if (light != null) m = _mul(light, m);
    }
    final same = List.generate(20, (i) => (m[i] - _identity[i]).abs() < 1e-6).every((e) => e);
    return same ? null : m;
  }

  ColorFilter get colorFilter {
    final m = matrix;
    if (m == null) return const ColorFilter.mode(Colors.transparent, BlendMode.dst);
    return ColorFilter.matrix(m);
  }

  // ── Export ffmpeg ─────────────────────────────────────────────────────────

  /// Chaîne de filtres ffmpeg équivalente (null = aucun traitement). Elle remplace `ReemFilter.ffmpeg` à l'export.
  String? get ffmpeg {
    if (isNone) return null;
    final parts = <String>[];

    final f = _filter.ffmpeg;
    if (f != null) parts.add(f);
    if (!adjust.isNone) {
      final a = adjust.asFilter.ffmpeg;
      if (a != null) parts.add(a);
    }
    if (effects.lightWarm > 0 || effects.lightCool > 0) {
      final l = _lightFilter.ffmpeg;
      if (l != null) parts.add(l);
    }

    // Zoom fixe : on agrandit puis on recadre au centre (dimensions paires)
    if (effects.zoom > 0.02) {
      final z = zoomScale.toStringAsFixed(3);
      parts.add('scale=trunc(iw*$z/2)*2:trunc(ih*$z/2)*2,crop=trunc(iw/$z/2)*2:trunc(ih/$z/2)*2');
    }
    // Flou doux et adoucissement : unsharp à montant négatif (= flou léger)
    final soften = (effects.blur * 0.9 + adjust.soften * 0.5).clamp(0.0, 1.5);
    if (soften > 0.02) {
      parts.add('unsharp=13:13:-${soften.toStringAsFixed(2)}:13:13:0');
    }
    if (effects.clarity > 0.02) {
      parts.add('unsharp=5:5:${(0.3 + effects.clarity * 1.2).toStringAsFixed(2)}:5:5:0');
    }
    final v = vignetteStrength;
    if (v >= 0.12) {
      parts.add('vignette=PI/${(2 + 3 * v.clamp(0.0, 1.0)).toStringAsFixed(2)}');
    }
    final g = (grainStrength * 20).round();
    if (g > 0) parts.add('noise=alls=$g:allf=t');

    return parts.isEmpty ? null : parts.join(',');
  }

  /// Ce look sous la forme d'un ReemFilter : les services de montage existants (ffmpeg de l'application)
  /// lisent `.ffmpeg` / `.matrix` sans rien changer, et appliquent donc intensité, effets et ajustements.
  ReemFilter get asFilter => ReemLookFilter._(this, _filter);

  /// Valeurs numériques envoyées au serveur de montage (navigateur) : il reconstruit la même chaîne ffmpeg.
  /// Jamais de texte libre : uniquement des nombres bornés.
  Map<String, dynamic> get serverSpec => {
        'soften': adjust.soften,
        'adj_brightness': adjust.brightness,
        'adj_contrast': adjust.contrast,
        'adj_saturation': adjust.saturation,
        'adj_temperature': adjust.temperature,
        'adj_exposure': adjust.exposure,
        'blur': effects.blur,
        'clarity': effects.clarity,
        'zoom': effects.zoom,
        'light_warm': effects.lightWarm,
        'light_cool': effects.lightCool,
        'vignette': vignetteStrength,
        'grain': grainStrength,
      };

  // ── Sauvegarde (transmission caméra → éditeur → stories) ──────────────────

  ReemLook copyWith({int? filterIndex, double? intensity, ReemAdjust? adjust, ReemEffects? effects}) => ReemLook(
        filterIndex: filterIndex ?? this.filterIndex,
        intensity: intensity ?? this.intensity,
        adjust: adjust ?? this.adjust,
        effects: effects ?? this.effects,
      );

  Map<String, dynamic> toJson() => {
        'filter': filterIndex,
        'intensity': intensity,
        'adjust': adjust.toJson(),
        'effects': effects.toJson(),
      };

  static ReemLook fromJson(Map<String, dynamic>? j) {
    if (j == null) return none;
    return ReemLook(
      filterIndex: (j['filter'] as num?)?.toInt() ?? 0,
      intensity: ((j['intensity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.2),
      adjust: ReemAdjust.fromJson((j['adjust'] as Map?)?.cast<String, dynamic>()),
      effects: ReemEffects.fromJson((j['effects'] as Map?)?.cast<String, dynamic>()),
    );
  }
}

/// Un ReemFilter qui porte tout un ReemLook (voir ReemLook.asFilter).
class ReemLookFilter extends ReemFilter {
  ReemLookFilter._(this.look, ReemFilter f)
      : super(
          f.name,
          f.group,
          sat: f.sat,
          contrast: f.contrast,
          brightness: f.brightness,
          r: f.r,
          g: f.g,
          b: f.b,
          fade: f.fade,
          sepia: f.sepia,
          sepiaMix: f.sepiaMix,
        );

  final ReemLook look;

  @override
  bool get isNone => look.isNone;

  @override
  List<double>? get matrix => look.matrix;

  @override
  String? get ffmpeg => look.ffmpeg;
}
