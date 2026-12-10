import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:kyant_glass/kyant_glass.dart';

/// Height the floating capsule occupies from the bottom edge, including its
/// margin and safe area. Lists add this as bottom padding so their last row can
/// scroll clear of the capsule instead of hiding behind it.
const double kGlassCapsuleBottomInset = 84;

/// A floating liquid-glass capsule tab bar. Unlike a full-width bar it leaves
/// the area beside it transparent, so content shows through and reads as one
/// continuous surface — the iOS 26/27 floating tab bar.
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

  @override
  Widget build(BuildContext context) {
    final dark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    final tint = dark
        ? const Color(0x4D1C1C1E)
        : const Color(0x66FFFFFF);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 0, 28, 12),
        child: KyantGlass(
          radius: 30,
          // Lighter blur keeps the content behind readable; a taller, stronger
          // refraction band makes the lens edge visible on a 60px capsule.
          blur: 3,
          refractionHeight: 24,
          refractionAmount: 18,
          dispersion: .5,
          depth: true,
          tint: tint,
          highlight: .75,
          shadow: const KyantShadow(radius: 20, offset: Offset(0, 8)),
          innerShadow: const KyantShadow.inner(),
          child: SizedBox(
            height: 60,
            child: Row(
              children: [
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: _CapsuleTabButton(
                      item: items[i],
                      selected: i == selectedIndex,
                      dark: dark,
                      onTap: () => onSelected(i),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class GlassCapsuleTab {
  const GlassCapsuleTab({required this.icon, required this.label});
  final Widget icon;
  final String label;
}

class _CapsuleTabButton extends StatelessWidget {
  const _CapsuleTabButton({
    required this.item,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final GlassCapsuleTab item;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = dark ? CupertinoColors.white : CupertinoColors.black;
    final muted = CupertinoColors.systemGrey.resolveFrom(context);
    final color = selected ? accent : muted;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconTheme(
            data: IconThemeData(color: color, size: 22),
            child: item.icon,
          ),
          const SizedBox(height: 2),
          Text(
            item.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}
