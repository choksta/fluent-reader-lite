import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:fluent_reader_lite/components/glass_tab_bar.dart';
import 'package:kyant_glass/kyant_glass.dart';

import 'ios_bar_layout.dart';

// Keep the underlap layout stable when the accessibility preference changes.
// Liquid glass needs the bar to be translucent, so this is enabled on Android
// too (not just iOS) to let the backdrop show through.
bool get readerBarBlurEnabled => true;

bool readerReduceTransparency(BuildContext context) =>
    defaultTargetPlatform == TargetPlatform.iOS &&
    IosBarLayoutScope.maybeOf(context)?.layout?.reduceTransparency == true;

Color readerBarColor(BuildContext context, [Color? background]) {
  final color = CupertinoDynamicColor.resolve(
    background ?? CupertinoColors.systemBackground,
    context,
  );
  // A light tint keeps text legible over busy content while still letting the
  // liquid-glass refraction show what scrolls underneath.
  return color.withValues(
    alpha: readerReduceTransparency(context) ? 1 : 0.56,
  );
}

/// Applies the preference to default Cupertino bars, including settings pages.
class ReaderTransparencyTheme extends StatelessWidget {
  const ReaderTransparencyTheme({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = CupertinoTheme.of(context);
    return CupertinoTheme(
      data: readerReduceTransparency(context)
          ? theme.copyWith(
              barBackgroundColor: CupertinoDynamicColor.resolve(
                theme.barBackgroundColor,
                context,
              ).withValues(alpha: 1),
            )
          : theme,
      child: child,
    );
  }
}

Border readerBarBorder(BuildContext context) => Border(
  bottom: BorderSide(
    color: CupertinoDynamicColor.resolve(CupertinoColors.separator, context),
    // Paint inside the bar instead of centering a hairline on its clipped edge.
    width: 1 / MediaQuery.devicePixelRatioOf(context),
  ),
);

/// Clips the filter to its own bar, including when it overlays a WKWebView.
class ReaderBarBackground extends StatelessWidget {
  const ReaderBarBackground({
    super.key,
    required this.color,
    required this.child,
    this.blur = true,
    this.border,
  });

  final Color color;
  final Widget child;
  final bool blur;
  final Border? border;

  @override
  Widget build(BuildContext context) {
    final reduceTransparency = readerReduceTransparency(context);
    // Transparent inner bars only arrange controls; the outer bar owns its fill.
    final background = reduceTransparency && color.a > 0
        ? color.withValues(alpha: 1)
        : color;
    final glass = blur && !reduceTransparency && background.a < 1;
    final content = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(border: border),
      child: ColoredBox(
        // The glass shader supplies the frosted fill; keep the tint transparent
        // enough that the backdrop shows through.
        color: glass ? const Color(0x00000000) : background,
        child: child,
      ),
    );
    return ClipRect(
      child: glass
          ? KyantGlass(
              // A navigation bar spans the full width, so square corners and a
              // gentle refraction keep the edge from bowing content awkwardly.
              // Keep the highlight low: a wide bar turns into a white wash if the
              // rim light is strong across the whole span.
              radius: 0,
              blur: 8,
              refractionHeight: 16,
              refractionAmount: 9,
              dispersion: .3,
              tint: background,
              highlight: .3,
              innerShadow: const KyantShadow.inner(
                radius: 1,
                offset: Offset(0, -0.5),
                color: Color(0x14000000),
              ),
              child: content,
            )
          : content,
    );
  }
}

/// Keeps the surrounding layout and hit region fixed while allowing scrolling
/// content to paint under a bar. The child receives the covered area as padding.
class ReaderBarUnderlap extends StatelessWidget {
  const ReaderBarUnderlap({
    super.key,
    required this.insets,
    required this.child,
  });

  final EdgeInsets insets;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => OverflowBox(
      alignment: insets.top > 0 ? Alignment.bottomCenter : Alignment.topCenter,
      minHeight: constraints.maxHeight + insets.vertical,
      maxHeight: constraints.maxHeight + insets.vertical,
      child: MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(padding: MediaQuery.paddingOf(context) + insets),
        child: child,
      ),
    ),
  );
}

/// The list paints below the tab bar while its scrollbar stays above it.
/// The pinned header's inset applies only to the scrollbar, keeping list
/// positions, scroll range and viewport dimensions unchanged.
class ReaderListScrollbar extends StatelessWidget {
  const ReaderListScrollbar({
    super.key,
    required this.slivers,
    this.topInset,
    this.controller,
  });

  final List<Widget> slivers;

  /// Optional controller so callers can save/restore the scroll offset.
  final ScrollController? controller;

  /// Height covered by the pinned navigation bar, including the status area.
  final double? topInset;

  @override
  Widget build(BuildContext context) {
    // Like SeeReborn: content paints all the way to the physical bottom and
    // the gesture bar sits on top of it. A trailing reserve here leaves a dead
    // strip under the handle that reads as an opaque, un-immersive bar.
    // shortcut: the last row can sit under the floating capsule; scroll it up
    // to read it. Upgrade only if full last-row visibility matters more.
    final bottom = 0.0;
    final contentMediaQuery = MediaQuery.of(context)
        .removePadding(removeBottom: true);
    final scrollbarMediaQuery = readerBarBlurEnabled && topInset != null
        ? contentMediaQuery.copyWith(
            padding: contentMediaQuery.padding.copyWith(top: topInset),
          )
        : contentMediaQuery;
    // The list must paint all the way to the physical bottom edge so content
    // really does pass under the capsule and the gesture bar. Shrinking the
    // viewport by `bottom` and trying to win it back with OverflowBox left a
    // clipped dead strip at the bottom — content was cut mid-line instead of
    // showing through. Keep the reserve only as trailing scroll padding, which
    // is what actually keeps the last row clear of the capsule.
    return MediaQuery(
      data: scrollbarMediaQuery,
      child: CupertinoScrollbar(
        child: MediaQuery(
          data: contentMediaQuery,
          child: Builder(
            builder: (scrollbarContext) =>
                NotificationListener<ScrollMetricsNotification>(
                  onNotification: (notification) {
                    if (bottom == 0 || notification.depth != 0) return false;
                    ScrollMetricsNotification(
                      metrics: _metrics(notification.metrics, bottom),
                      context: notification.context,
                    ).dispatch(scrollbarContext);
                    return true;
                  },
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (bottom == 0 || notification.depth != 0) return false;
                      final metrics = _metrics(notification.metrics, bottom);
                      final origin = notification.context ?? scrollbarContext;
                      final ScrollNotification adjusted;
                      if (notification is ScrollStartNotification) {
                        adjusted = ScrollStartNotification(
                          metrics: metrics,
                          context: origin,
                          dragDetails: notification.dragDetails,
                        );
                      } else if (notification is ScrollUpdateNotification) {
                        adjusted = ScrollUpdateNotification(
                          metrics: metrics,
                          context: origin,
                          dragDetails: notification.dragDetails,
                          scrollDelta: notification.scrollDelta,
                        );
                      } else if (notification is OverscrollNotification) {
                        adjusted = OverscrollNotification(
                          metrics: metrics,
                          context: origin,
                          dragDetails: notification.dragDetails,
                          overscroll: notification.overscroll,
                          velocity: notification.velocity,
                        );
                      } else if (notification is ScrollEndNotification) {
                        adjusted = ScrollEndNotification(
                          metrics: metrics,
                          context: origin,
                          dragDetails: notification.dragDetails,
                        );
                      } else if (notification is UserScrollNotification) {
                        adjusted = UserScrollNotification(
                          metrics: metrics,
                          context: origin,
                          direction: notification.direction,
                        );
                      } else {
                        return false;
                      }
                      adjusted.dispatch(scrollbarContext);
                      return true;
                    },
                    child: CustomScrollView(
                      controller: controller,
                      slivers: [
                        ...slivers,
                        if (bottom > 0)
                          SliverToBoxAdapter(
                            child: SizedBox(height: bottom),
                          ),
                      ],
                    ),
                  ),
                ),
          ),
        ),
      ),
    );
  }

  ScrollMetrics _metrics(ScrollMetrics metrics, double bottom) =>
      metrics.copyWith(viewportDimension: metrics.viewportDimension - bottom);
}
