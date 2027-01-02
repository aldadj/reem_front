import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/reem_filters.dart';
import '../theme/reem_theme.dart';
import '../widgets/filter_thumb.dart';
import 'reem_look.dart';

/// Affiche un look (couleur, flou, zoom, vignette, grain) par-dessus l'aperçu caméra ou le lecteur de l'éditeur.
/// `applyColor` : faux quand la couleur est déjà appliquée autrement (navigateur : filtre SVG sur la vidéo HTML).
/// `applySpatial` : faux quand le flou/zoom sont impossibles (vidéo HTML du navigateur).
class ReemLookView extends StatelessWidget {
  const ReemLookView({super.key, required this.look, required this.child, this.applyColor = true, this.applySpatial = true});

  final ReemLook look;
  final Widget child;
  final bool applyColor;
  final bool applySpatial;

  @override
  Widget build(BuildContext context) {
    // La structure ne change JAMAIS d'un filtre à l'autre : sinon l'image de la caméra
    // est recréée à chaque changement et finit par rester noire.
    const identity = ColorFilter.matrix(<double>[1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]);
    final blur = applySpatial ? look.blurSigma : 0.0;
    final v = look.vignetteStrength;
    final g = look.grainStrength;
    return Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(
          enabled: blur > 0.05,
          imageFilter: ui_blur(blur > 0.05 ? blur : 1),
          child: ColorFiltered(
            colorFilter: applyColor && look.matrix != null ? look.colorFilter : identity,
            child: ClipRect(child: Transform.scale(scale: applySpatial ? math.max(1.0, look.zoomScale) : 1.0, child: child)),
          ),
        ),
        if (v >= 0.05)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: 1.15,
                  colors: [Colors.transparent, Colors.black.withValues(alpha: 0.38 * v.clamp(0.0, 1.0))],
                  stops: const [0.55, 1.0],
                ),
              ),
            ),
          ),
        if (g >= 0.03) IgnorePointer(child: _Grain(strength: g)),
      ],
    );
  }
}

// Flou gaussien (dart:ui) sans importer toute la bibliothèque dans l'espace de noms
ImageFilter ui_blur(double sigma) => ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal);

class _Grain extends StatefulWidget {
  const _Grain({required this.strength});
  final double strength;

  @override
  State<_Grain> createState() => _GrainState();
}

class _GrainState extends State<_Grain> {
  Timer? _timer;
  int _seed = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 110), (_) {
      if (mounted) setState(() => _seed++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: CustomPaint(painter: _GrainPainter(_seed, widget.strength), size: Size.infinite));
}

class _GrainPainter extends CustomPainter {
  _GrainPainter(this.seed, this.strength);
  final int seed;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(seed);
    final count = (250 + 450 * strength).round();
    final light = Paint()..color = Colors.white.withValues(alpha: 0.22 * strength.clamp(0.0, 1.0));
    final dark = Paint()..color = Colors.black.withValues(alpha: 0.28 * strength.clamp(0.0, 1.0));
    for (var i = 0; i < count; i++) {
      canvas.drawRect(Rect.fromLTWH(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height, 1.6, 1.6), i.isEven ? light : dark);
    }
  }

  @override
  bool shouldRepaint(_GrainPainter old) => old.seed != seed || old.strength != strength;
}

/// Planche « Filtres · Effets · Réglages » : on voit le résultat en direct derrière (fond transparent).
/// `look` est la source de vérité de l'écran appelant : chaque changement y est écrit tout de suite.
Future<void> showReemLookSheet(
  BuildContext context, {
  required ValueNotifier<ReemLook> look,
  int initialTab = 0,
  ValueChanged<int>? onFilterChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    barrierColor: Colors.transparent,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => _LookSheet(look: look, initialTab: initialTab, onFilterChanged: onFilterChanged),
  );
}

class _LookSheet extends StatefulWidget {
  const _LookSheet({required this.look, required this.initialTab, this.onFilterChanged});
  final ValueNotifier<ReemLook> look;
  final int initialTab;
  final ValueChanged<int>? onFilterChanged;

  @override
  State<_LookSheet> createState() => _LookSheetState();
}

class _LookSheetState extends State<_LookSheet> {
  late int _tab = widget.initialTab;
  String _group = 'REEM';

  ReemLook get _look => widget.look.value;

  void _set(ReemLook l) {
    widget.look.value = l;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(0, 8, 0, 10 + bottom),
      decoration: const BoxDecoration(
        color: Color(0xE60B0714), // fond REEM, légèrement transparent
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 38, height: 4, margin: const EdgeInsets.only(bottom: 8), decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final t in const [(0, 'Filtres'), (1, 'Effets'), (2, 'Réglages')])
                GestureDetector(
                  onTap: () => setState(() => _tab = t.$1),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(t.$2, style: TextStyle(color: _tab == t.$1 ? Colors.white : Colors.white54, fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 4),
                      Container(height: 3, width: 26, decoration: BoxDecoration(gradient: _tab == t.$1 ? ReemColors.gradient : null, borderRadius: BorderRadius.circular(2))),
                    ]),
                  ),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => _set(_tab == 0 ? _look.copyWith(filterIndex: 0, intensity: 1.0) : _tab == 1 ? _look.copyWith(effects: ReemEffects.none) : _look.copyWith(adjust: ReemAdjust.none)),
                child: const Text('Réinitialiser', style: TextStyle(color: ReemColors.accent, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 6),
            ],
          ),
          const SizedBox(height: 4),
          if (_tab == 0) _filtersTab(),
          if (_tab == 1) _effectsTab(),
          if (_tab == 2) _adjustTab(),
        ],
      ),
    );
  }

  SliderThemeData _theme(BuildContext c) => SliderTheme.of(c).copyWith(
        activeTrackColor: ReemColors.primary,
        inactiveTrackColor: Colors.white24,
        thumbColor: Colors.white,
        overlayColor: ReemColors.primary.withValues(alpha: 0.2),
        trackHeight: 3,
      );

  Widget _slider(String label, double value, double min, double max, ValueChanged<double> onChanged, {String? shown}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(children: [
        SizedBox(width: 96, child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600))),
        Expanded(
          child: SliderTheme(
            data: _theme(context),
            child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
          ),
        ),
        SizedBox(width: 38, child: Text(shown ?? '${(value * 100).round()}', textAlign: TextAlign.right, style: const TextStyle(color: Colors.white54, fontSize: 12))),
      ]),
    );
  }

  // ── Filtres ──
  Widget _filtersTab() {
    final groups = ReemFilters.groups;
    final indices = <int>[
      if (_group == 'REEM') ...ReemFilters.featured else for (var i = 0; i < ReemFilters.all.length; i++) if (ReemFilters.all[i].group == _group) i,
    ];
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(
        height: 32,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          itemCount: groups.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            final sel = groups[i] == _group;
            return GestureDetector(
              onTap: () => setState(() => _group = groups[i]),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13),
                alignment: Alignment.center,
                decoration: BoxDecoration(gradient: sel ? ReemColors.gradient : null, color: sel ? null : Colors.white12, borderRadius: BorderRadius.circular(16)),
                child: Text(groups[i], style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: sel ? FontWeight.w800 : FontWeight.w500)),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 10),
      SizedBox(
        height: 100,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          itemCount: indices.length,
          itemBuilder: (_, k) {
            final index = indices[k];
            final f = ReemFilters.all[index];
            final sel = index == _look.filterIndex;
            return GestureDetector(
              onTap: () {
                widget.onFilterChanged?.call(index);
                _set(_look.copyWith(filterIndex: index, intensity: 1.0));
              },
              child: RepaintBoundary(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 66,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(children: [
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(shape: BoxShape.circle, gradient: sel ? ReemColors.gradient : null, color: sel ? null : Colors.white24),
                      child: ClipOval(child: FilterThumb(filter: f, index: index, size: 56)),
                    ),
                    const SizedBox(height: 5),
                    Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: sel ? Colors.white : Colors.white70, fontSize: 11, fontWeight: sel ? FontWeight.w800 : FontWeight.w500)),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
      if (_look.filterIndex != 0) _slider('Intensité', _look.intensity, 0, 1.2, (v) => _set(_look.copyWith(intensity: v))),
    ]);
  }

  // ── Effets ──
  Widget _effectsTab() {
    final e = _look.effects;
    final spatial = !kIsWeb; // flou et zoom : impossibles sur la vidéo HTML du navigateur
    return Column(mainAxisSize: MainAxisSize.min, children: [
      _slider('Vignettage', e.vignette, 0, 1, (v) => _set(_look.copyWith(effects: e.copyWith(vignette: v)))),
      _slider('Grain', e.grain, 0, 1, (v) => _set(_look.copyWith(effects: e.copyWith(grain: v)))),
      _slider('Lumière chaude', e.lightWarm, 0, 1, (v) => _set(_look.copyWith(effects: e.copyWith(lightWarm: v)))),
      _slider('Lumière froide', e.lightCool, 0, 1, (v) => _set(_look.copyWith(effects: e.copyWith(lightCool: v)))),
      if (spatial) _slider('Flou doux', e.blur, 0, 1, (v) => _set(_look.copyWith(effects: e.copyWith(blur: v)))),
      if (spatial) _slider('Zoom', e.zoom, 0, 1, (v) => _set(_look.copyWith(effects: e.copyWith(zoom: v))), shown: '×${(1 + 0.3 * e.zoom).toStringAsFixed(2)}'),
      _slider('Netteté', e.clarity, 0, 1, (v) => _set(_look.copyWith(effects: e.copyWith(clarity: v)))),
      if (!spatial)
        const Padding(
          padding: EdgeInsets.fromLTRB(18, 4, 18, 2),
          child: Text('Flou et zoom sont disponibles dans l’application mobile.', style: TextStyle(color: Colors.white38, fontSize: 11.5)),
        ),
    ]);
  }

  // ── Réglages ──
  Widget _adjustTab() {
    final a = _look.adjust;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      _slider('Adoucir', a.soften, 0, 1, (v) => _set(_look.copyWith(adjust: a.copyWith(soften: v)))),
      _slider('Luminosité', a.brightness, -1, 1, (v) => _set(_look.copyWith(adjust: a.copyWith(brightness: v)))),
      _slider('Contraste', a.contrast, -1, 1, (v) => _set(_look.copyWith(adjust: a.copyWith(contrast: v)))),
      _slider('Saturation', a.saturation, -1, 1, (v) => _set(_look.copyWith(adjust: a.copyWith(saturation: v)))),
      _slider('Température', a.temperature, -1, 1, (v) => _set(_look.copyWith(adjust: a.copyWith(temperature: v)))),
      _slider('Exposition', a.exposure, -1, 1, (v) => _set(_look.copyWith(adjust: a.copyWith(exposure: v)))),
      const Padding(
        padding: EdgeInsets.fromLTRB(18, 2, 18, 0),
        child: Text('« Adoucir » assouplit légèrement toute l’image ; ce n’est pas un lissage ciblé du visage.', style: TextStyle(color: Colors.white38, fontSize: 11.5)),
      ),
    ]);
  }
}
