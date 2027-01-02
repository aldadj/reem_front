import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

/// Rangée de cercles derrière le déclencheur : 5 visibles, celui du milieu est choisi.
/// Boucle sans fin à partir de 6 éléments ; en dessous, la rangée s'arrête aux extrémités.
class CameraCarousel extends StatefulWidget {
  const CameraCarousel({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    required this.onTap,
    required this.itemBuilder,
  });

  final List<int> items;

  /// Élément centré (doit être dans [items]).
  final int selected;
  final ValueChanged<int> onSelected;
  final ValueChanged<int> onTap;
  final Widget Function(int item) itemBuilder;

  static bool loops(int count) => count >= 6;

  @override
  State<CameraCarousel> createState() => _CameraCarouselState();
}

class _CameraCarouselState extends State<CameraCarousel> {
  late PageController _pager = _newPager();
  int _moves = 0; // animations lancées par le code : leurs pages intermédiaires ne sont pas des choix

  int get _count => widget.items.length;
  bool get _loop => CameraCarousel.loops(_count);

  PageController _newPager() {
    final index = widget.items.indexOf(widget.selected);
    return PageController(
      viewportFraction: 0.2,
      initialPage: (_loop ? _count * 1000 : 0) + (index < 0 ? 0 : index),
    );
  }

  @override
  void didUpdateWidget(CameraCarousel old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.items, widget.items)) {
      final previous = _pager;
      _pager = _newPager();
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    } else if (old.selected != widget.selected) {
      _goToSelected();
    }
  }

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  Future<void> _goToSelected() async {
    if (!_pager.hasClients) return;
    final page = _pager.page!.round();
    var delta = widget.items.indexOf(widget.selected) - page % _count;
    if (_loop) {
      // Chemin le plus court dans la boucle
      if (delta > _count / 2) delta -= _count;
      if (delta < -_count / 2) delta += _count;
    }
    if (delta == 0) return;
    _moves++;
    try {
      if (delta.abs() > 4) {
        _pager.jumpToPage(page + delta);
      } else {
        await _pager.animateToPage(
          page + delta,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    } finally {
      _moves--;
    }
  }

  void _report() {
    if (!mounted || _moves > 0 || !_pager.hasClients) return;
    final item = widget.items[_pager.page!.round() % _count];
    if (item != widget.selected) widget.onSelected(item);
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollEndNotification>(
        onNotification: (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _report());
          return false;
        },
        child: PageView.builder(
          key: ObjectKey(_pager),
          controller: _pager,
          itemCount: _loop ? null : _count,
          onPageChanged: (_) => _report(),
          itemBuilder: (context, page) {
            final item = widget.items[page % _count];
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onTap(item),
              // Le cercle centré est dessiné dans le déclencheur
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 160),
                opacity: item == widget.selected ? 0 : 1,
                child: Center(child: widget.itemBuilder(item)),
              ),
            );
          },
        ),
      );
}
