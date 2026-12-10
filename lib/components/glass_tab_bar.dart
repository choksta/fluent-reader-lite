import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:kyant_glass/kyant_glass.dart';

/// Height the floating capsule occupies from the bottom edge, including its
/// margin. Lists add this as bottom padding (plus the safe-area inset) so their
/// last row can scroll clear of the capsule instead of hiding behind it.
/// Must stay equal to `_height + _bottomMargin` below, so the empty strip under
/// the capsule is no taller than the capsule itself.
const double kGlassCapsuleBottomInset = 54;

/// A floating liquid-glass capsule tab bar.
///
/// The surface itself delegates to the library's [LiquidBottomTabs] rather than
/// a hand-rolled [KyantGlass] slab. That distinction is the whole effect: the
/// stock widget runs two backdrop domains — the page behind the capsule, and the
/// capsule plus its glyphs behind the *moving* selection lens — animated with
/// spring physics. A single static glass slab has no moving lens, so it only
/// ever reads as frosted plastic.
///
/// [KyantGlass.backdrop] stays null on purpose. On native that selects the
/// `composed` pipeline, which samples the already-painted scene through
/// `ImageFilter.shader` in the same frame — real refraction with no snapshot
/// lag and no GPU readback.
class GlassCapsuleTabBar extends StatelessWidget {
  const GlassCapsuleTabBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.items,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<GlassCapsuleTab> items;

  static const double _height = 50;
  static const double _sideMargin = 20;
  static const double _bottomMargin = 4;

  /// iOS 26/27 floating tab bars hug their content instead of spanning the
  /// screen, so the strip beside them keeps showing the list.
  static const double _maxWidth = 260;

  @override
  Widget build(BuildContext context) {
    final dark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    final accent = CupertinoColors.activeBlue.resolveFrom(context);
    final foreground = dark
        ? CupertinoColors.white.withValues(alpha: .58)
        : CupertinoColors.black.withValues(alpha: .52);
    // On a white list a faint white tint is optically invisible — the capsule
    // dissolves into the page. Real glass still reads there because of its rim
    // and its drop shadow, so the tint goes slightly denser than iOS uses on a
    // photo backdrop and the edge treatment below does the rest.
    // A white page with black text always blurs to mid-grey; the tint has to
    // lift that back toward white or the capsule reads as dirty. Too much tint
    // and it turns opaque, so this sits just past the midpoint.
    final tint = dark
        ? const Color(0x1AFFFFFF)
        : const Color(0x6BFFFFFF);
    final radius = BorderRadius.circular(_height / 2);
    // LiquidBottomTabs only reports a change when the index differs, so tapping
    // the already-selected tab never reaches onSelected — where the
    // scroll-to-top hook lives. Detect the double tap with a raw Listener:
    // GestureDetector's double-tap recognizer joins the gesture arena and
    // delays the inner tab's single tap, which is felt as a laggy switch.
    return _BarDoubleTapListener(
      onDoubleTap: (position) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return;
        final local = box.globalToLocal(position);
        final index = (local.dx / box.size.width * items.length).floor()
            .clamp(0, items.length - 1);
        onSelected(index);
      },
      child: SafeArea(
        top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          _sideMargin,
          0,
          _sideMargin,
          _bottomMargin,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = math.min(constraints.maxWidth, _maxWidth);
            return Center(
              child: SizedBox(
                width: width,
                height: _height,
                child: DecoratedBox(
                  // The library fixes its own shadow at 5% black, which is not
                  // enough to lift the capsule off a bright page. These layers
                  // are the standard glass recipe: a wide soft ambient shadow,
                  // a tight contact shadow that anchors the edge, and a 1px rim
                  // that catches light along the top of the curve.
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(
                      color: dark
                          ? const Color(0x33FFFFFF)
                          : const Color(0xB3FFFFFF),
                      width: 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: CupertinoColors.black.withValues(
                          alpha: dark ? .48 : .16,
                        ),
                        blurRadius: 22,
                        offset: const Offset(0, 8),
                        // Negative spread pulls the shadow back under the
                        // capsule; a wide one smeared grey into the gesture bar.
                        spreadRadius: -8,
                      ),
                      BoxShadow(
                        color: CupertinoColors.black.withValues(
                          alpha: dark ? .26 : .05,
                        ),
                        blurRadius: 3,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  child: LiquidBottomTabs(
                    tabs: [
                      for (final item in items)
                        KyantTab(label: item.label, icon: item.icon),
                    ],
                    selected: selectedIndex,
                    onChanged: onSelected,
                    width: width,
                    height: _height,
                    fontSize: 11,
                    contentSpacing: 3,
                    tint: tint,
                    accent: accent,
                    foreground: foreground,
                    // A 10px lens band on a 64px capsule reads as no refraction
                    // at all. Widening the band and pushing the amount makes the
                    // rim actually bend what scrolls behind it.
                    blur: 2,
                    lensHeight: 11,
                    lensAmount: 26,
                    indicatorHeight: 11,
                    indicatorAmount: 14,
                  ),
                ),
              ),
            );
          },
        ),
        ),
      ),
    );
  }
}

/// Raw double-tap detection that does not join the gesture arena, so it cannot
/// hold up the tab bar's own single-tap recognizer.
class _BarDoubleTapListener extends StatefulWidget {
  const _BarDoubleTapListener({required this.onDoubleTap, required this.child});

  final ValueChanged<Offset> onDoubleTap;
  final Widget child;

  @override
  State<_BarDoubleTapListener> createState() => _BarDoubleTapListenerState();
}

class _BarDoubleTapListenerState extends State<_BarDoubleTapListener> {
  DateTime? _last;

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerUp: (e) {
      final now = DateTime.now();
      if (_last != null &&
          now.difference(_last!) < const Duration(milliseconds: 300)) {
        widget.onDoubleTap(e.localPosition);
        _last = null;
      } else {
        _last = now;
      }
    },
    child: widget.child,
  );
}

class GlassCapsuleTab {
  const GlassCapsuleTab({required this.icon, required this.label});
  final IconData icon;
  final String label;
}
