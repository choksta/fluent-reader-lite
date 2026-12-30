import 'dart:async';

import 'package:flutter/rendering.dart';

import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/reader_bar.dart';
import 'package:fluent_reader_lite/components/article_item.dart';
import 'package:fluent_reader_lite/components/badge.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:fluent_reader_lite/components/mark_all_action_sheet.dart';
import 'package:fluent_reader_lite/components/my_action_sheet_action.dart';
import 'package:fluent_reader_lite/components/responsive_action_sheet.dart';
import 'package:fluent_reader_lite/components/sync_control.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/models/feed.dart';
import 'package:fluent_reader_lite/models/feeds_model.dart';
import 'package:fluent_reader_lite/models/item.dart';
import 'package:fluent_reader_lite/models/items_model.dart';
import 'package:fluent_reader_lite/models/source.dart';
import 'package:fluent_reader_lite/models/sources_model.dart';
import 'package:fluent_reader_lite/pages/article_page.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart' hide Badge;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tuple/tuple.dart';

import 'home_page.dart';

class ItemListPage extends StatefulWidget {
  final ScrollTopNotifier scrollTopNotifier;

  ItemListPage(this.scrollTopNotifier, {Key? key}) : super(key: key);

  @override
  _ItemListPageState createState() => _ItemListPageState();
}

class _ItemListPageState extends State<ItemListPage> {
  DateTime? lastLoadedMore;
  final ScrollController _scrollController = ScrollController();
  // Attached to the SliverList so the scroll memory can read the laid-out
  // rows' offsets (anchor article -> absolute top offset).
  final GlobalKey _sliverKey = GlobalKey();
  String? _scrollKey;
  RSSFeed? _feedRef;
  bool _restoring = false;
  bool _restored = false;
  Timer? _saveTimer;

  void _onScrollTop() {
    var expectedCanPop = widget.scrollTopNotifier.index == 1;
    if (expectedCanPop != Navigator.of(context).canPop()) {
      // Tapping the already-selected Home capsule from a source route used to
      // do nothing; go back to the tab root instead.
      Navigator.of(context).maybePop();
      return;
    }
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        curve: Curves.easeOut,
        duration: AppMotion.slide,
      );
    }
  }

  /// Stable key for the current feed ("all" or the sorted source ids).
  String _computeScrollKey() {
    final feed = getFeed();
    final sids = feed.sids!;
    if (sids.isEmpty) return "all";
    final sorted = sids.toList()..sort();
    return sorted.join(",");
  }

  RenderSliverList? _sliver() {
    final ro = _sliverKey.currentContext?.findRenderObject();
    return ro is RenderSliverList ? ro : null;
  }

  /// Absolute top offset (scroll pixels at which the row's top meets the
  /// viewport top) for every currently laid-out row, keyed by feed index.
  Map<int, double> _laidOutRowTops(RenderSliverList sliver) {
    final out = <int, double>{};
    var child = sliver.firstChild;
    var guard = 0;
    while (child != null && guard++ < 160) {
      final pd = child.parentData;
      if (pd is SliverMultiBoxAdaptorParentData && pd.index != null) {
        final viewport = RenderAbstractViewport.maybeOf(child);
        if (viewport != null) {
          out[pd.index!] = viewport.getOffsetToReveal(child, 0.0).offset;
        }
      }
      child = sliver.childAfter(child);
    }
    return out;
  }

  void _saveScroll() {
    if (_restoring || _scrollKey == null) return;
    if (!_scrollController.hasClients) return;
    final pixels = _scrollController.offset;
    String? anchor;
    var anchorOffset = 0.0;
    final sliver = _sliver();
    if (sliver != null && pixels > 1) {
      final tops = _laidOutRowTops(sliver);
      if (tops.isNotEmpty) {
        int? best;
        var bestTop = double.negativeInfinity;
        for (final e in tops.entries) {
          if (e.value <= pixels + 0.5 && e.value >= bestTop) {
            best = e.key;
            bestTop = e.value;
          }
        }
        if (best == null) {
          for (final e in tops.entries) {
            if (best == null || e.value < bestTop) {
              best = e.key;
              bestTop = e.value;
            }
          }
        }
        if (best != null) {
          final feed = _feedRef ?? getFeed();
          if (best < feed.iids.length && feed.iids[best] != null) {
            anchor = feed.iids[best];
            // Negative when the row's top is above the viewport top.
            anchorOffset = bestTop - pixels;
          }
        }
      }
    }
    Store.setFeedScroll(
      _scrollKey!,
      FeedScrollPos(pixel: pixels, anchor: anchor, anchorOffset: anchorOffset),
    );
  }

  // Throttle persistence: writing SharedPreferences on every scroll tick would
  // jank badly, so save at most once per ~500ms while scrolling.
  void _scheduleSave() {
    if (_restoring || _scrollKey == null) return;
    if (_saveTimer?.isActive ?? false) return;
    _saveTimer = Timer(const Duration(milliseconds: 500), _saveScroll);
  }

  /// Restore the saved offset. Loads more pages first when the saved position
  /// is deeper than the first page, so jumpTo can actually reach it.
  Future<void> _restoreScroll() async {
    if (_restored || _scrollKey == null) return;
    _restored = true;
    final saved = Store.getFeedScroll(_scrollKey!);
    if (saved == null || saved.pixel <= 0) return;
    final feed = _feedRef;
    if (feed == null) return;

    _restoring = true;
    widget.scrollTopNotifier.restoring = true;
    try {
      // Anchor first: if new articles were inserted above, the old pixel
      // offset points at a different article. Find the anchor's current index
      // (loading more pages until it is reachable) and land on that row.
      int? anchorIndex;
      final anchorId = saved.anchor;
      if (anchorId != null) {
        anchorIndex = feed.iids.indexOf(anchorId);
        var guard = 0;
        while (mounted && anchorIndex == -1 && !feed.allLoaded && guard < 40) {
          final before = feed.iids.length;
          await feed.loadMore();
          await WidgetsBinding.instance.endOfFrame;
          guard++;
          anchorIndex = feed.iids.indexOf(anchorId);
          if (feed.iids.length == before) break;
        }
      }
      if (!mounted || !_scrollController.hasClients) return;

      var target = saved.pixel;
      if (anchorIndex != null && anchorIndex >= 0) {
        // Jump near the old offset first so the anchor row gets laid out,
        // then correct from its measured top offset. Repeats a few times
        // because the first jump can miss when the layout shifted.
        var guess = saved.pixel;
        var resolved = false;
        for (var pass = 0; pass < 6 && !resolved; pass++) {
          final max = _scrollController.position.maxScrollExtent;
          _scrollController.jumpTo(guess.clamp(0.0, max));
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || !_scrollController.hasClients) return;
          final sliver = _sliver();
          if (sliver == null) break;
          final tops = _laidOutRowTops(sliver);
          final anchorTop = tops[anchorIndex];
          if (anchorTop != null) {
            final next = (anchorTop - saved.anchorOffset)
                .clamp(0.0, _scrollController.position.maxScrollExtent);
            if ((next - _scrollController.offset).abs() > 0.5) {
              _scrollController.jumpTo(next);
            }
            resolved = true;
            break;
          }
          if (tops.isEmpty) break;
          // Anchor not laid out yet: step toward it using the average row
          // height of the currently laid-out rows.
          final nearest = tops.entries.reduce(
            (a, b) => (a.key - anchorIndex!).abs() <=
                    (b.key - anchorIndex).abs()
                ? a
                : b,
          );
          var avg = 80.0;
          if (tops.length >= 2) {
            final vals = tops.values.toList()..sort();
            avg = (vals.last - vals.first) / (vals.length - 1);
          }
          guess = nearest.value +
              (anchorIndex - nearest.key) * avg -
              saved.anchorOffset;
          if (guess < 0) guess = 0;
        }
        if (resolved) return;
        // Fall through to the legacy pixel restore if anchor resolving failed.
        target = saved.pixel;
      }

      // Legacy / anchor-less path: grow the list until the pixel offset is
      // reachable, then jump to it.
      var guard = 0;
      while (mounted &&
          _scrollController.hasClients &&
          !feed.allLoaded &&
          _scrollController.position.maxScrollExtent < target &&
          guard < 40) {
        final before = feed.iids.length;
        await feed.loadMore();
        await WidgetsBinding.instance.endOfFrame;
        guard++;
        if (feed.iids.length == before) break; // no progress
      }
      if (!mounted || !_scrollController.hasClients) return;
      final max = _scrollController.position.maxScrollExtent;
      _scrollController.jumpTo(target.clamp(0.0, max));
    } finally {
      _restoring = false;
      widget.scrollTopNotifier.restoring = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _feedRef = getFeed();
    final key = _computeScrollKey();
    if (key != _scrollKey) {
      _scrollKey = key;
      _restored = false;
    }
  }

  @override
  void initState() {
    super.initState();
    widget.scrollTopNotifier.addListener(_onScrollTop);
    _scrollController.addListener(_scheduleSave);
  }

  @override
  void dispose() {
    widget.scrollTopNotifier.removeListener(_onScrollTop);
    _saveTimer?.cancel();
    _saveScroll();
    _scrollController.removeListener(_scheduleSave);
    _scrollController.dispose();
    super.dispose();
  }

  RSSFeed getFeed() {
    // A source route can outlive its source (deleted or not yet initialised).
    // Falling back to `all` keeps the list renderable instead of returning null
    // into a caller that immediately dereferences it.
    final source = Global.feedsModel!.source;
    return ModalRoute.of(context)!.settings.arguments != null && source != null
        ? source
        : Global.feedsModel!.all;
  }

  bool _onScroll(ScrollNotification scrollInfo) {
    var feed = getFeed();
    // Never consume the notification: home_page listens above us to hide the
    // floating tab bar while scrolling. Prefetch before hitting the bottom so
    // reaching the end of the loaded page does not show a spinner.
    if (ModalRoute.of(context)!.isCurrent &&
        feed.initialized &&
        !feed.loading &&
        !feed.allLoaded &&
        scrollInfo.metrics.extentAfter < 400 &&
        scrollInfo.metrics.pixels >= scrollInfo.metrics.maxScrollExtent * 0.8 &&
        (lastLoadedMore == null ||
            DateTime.now().difference(lastLoadedMore!).inSeconds > 1)) {
      lastLoadedMore = DateTime.now();
      feed.loadMore();
    }
    return false;
  }

  void _openMarkAllModal() {
    showResponsiveActionSheet(
      context: context,
      builder: (context) => MarkAllActionSheet(getFeed().effectiveSourceIds),
    );
  }

  static const _iconPadding = Padding(padding: EdgeInsets.only(left: 24));

  static Widget _actionLabel(String label) =>
      Expanded(child: Text(label, textAlign: TextAlign.center));

  void _openFilterModal() {
    showResponsiveActionSheet(
      context: context,
      builder: (context) {
        final feed = getFeed();
        final sheet = CupertinoActionSheet(
          title: Text(S.of(context).filter),
          actions: [
            MyActionSheetAction(
              child: Row(
                children: [
                  Icon(CupertinoIcons.today),
                  _actionLabel(S.of(context).allArticles),
                  if (feed.filterType == FilterType.All)
                    const Icon(CupertinoIcons.check_mark, size: 16)
                  else
                    _iconPadding,
                ],
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
              ),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
                feed.setFilter(FilterType.All);
                _onScrollTop();
              },
            ),
            MyActionSheetAction(
              child: Row(
                children: [
                  Icon(Icons.radio_button_checked),
                  _actionLabel(S.of(context).unreadOnly),
                  if (feed.filterType == FilterType.Unread)
                    const Icon(CupertinoIcons.check_mark, size: 16)
                  else
                    _iconPadding,
                ],
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
              ),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
                feed.setFilter(FilterType.Unread);
                _onScrollTop();
              },
            ),
            MyActionSheetAction(
              child: Row(
                children: [
                  Icon(CupertinoIcons.star_fill),
                  _actionLabel(S.of(context).starredOnly),
                  if (feed.filterType == FilterType.Starred)
                    const Icon(CupertinoIcons.check_mark, size: 16)
                  else
                    _iconPadding,
                ],
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
              ),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
                feed.setFilter(FilterType.Starred);
                _onScrollTop();
              },
            ),
            MyActionSheetAction(
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.search,
                    color: CupertinoColors.activeBlue,
                  ),
                  _actionLabel(
                    feed.search.length > 0
                        ? S.of(context).editKeyword
                        : S.of(context).search,
                  ),
                  _iconPadding,
                ],
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
              ),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
                _editSearchKeyword();
              },
            ),
            if (feed.search.length > 0)
              for (final option in [
                (0, S.of(context).anyTime),
                (7, S.of(context).last7Days),
                (30, S.of(context).last30Days),
              ])
                MyActionSheetAction(
                  child: Row(
                    children: [
                      Icon(
                        feed.searchDays == option.$1
                            ? CupertinoIcons.check_mark_circled_solid
                            : CupertinoIcons.time,
                        color: feed.searchDays == option.$1
                            ? AppColors.accent
                            : null,
                      ),
                      _actionLabel(option.$2),
                      _iconPadding,
                    ],
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  ),
                  onPressed: () {
                    Navigator.of(context, rootNavigator: true).pop();
                    feed.setSearchDays(option.$1);
                    _onScrollTop();
                  },
                ),
            if (feed.search.length > 0)
              MyActionSheetAction(
                isDestructiveAction: true,
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.clear_fill,
                      color: CupertinoColors.destructiveRed,
                    ),
                    _actionLabel(S.of(context).clearSearch),
                    _iconPadding,
                  ],
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                ),
                onPressed: () {
                  Navigator.of(context, rootNavigator: true).pop();
                  feed.performSearch("");
                  _onScrollTop();
                },
              ),
          ],
          cancelButton: MyActionSheetAction(
            child: Text(S.of(context).cancel),
            onPressed: () {
              Navigator.of(context, rootNavigator: true).pop();
            },
          ),
        );
        return sheet;
      },
    );
  }

  void _editSearchKeyword() async {
    final keyword = await Navigator.of(context).pushNamed<String>(
      '/search',
      arguments: getFeed().search,
    );
    if (keyword == null) return;
    getFeed().performSearch(keyword);
    _onScrollTop();
  }

  void _clearSearch() {
    getFeed().performSearch('');
    _onScrollTop();
  }

  void _openActionSheet(RSSItem item) {
    showResponsiveActionSheet(
      context: context,
      builder: (context) {
        final sheet = CupertinoActionSheet(
          actions: [
            MyActionSheetAction(
              child: Row(
                children: [
                  Icon(
                    item.hasRead
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  _actionLabel(
                    item.hasRead
                        ? S.of(context).markUnread
                        : S.of(context).markRead,
                  ),
                  _iconPadding,
                ],
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
              ),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
                Global.itemsModel!.updateItem(item.id, read: !item.hasRead);
              },
            ),
            MyActionSheetAction(
              child: Row(
                children: [
                  Icon(
                    item.starred
                        ? CupertinoIcons.star
                        : CupertinoIcons.star_fill,
                  ),
                  _actionLabel(
                    item.starred ? S.of(context).unstar : S.of(context).star,
                  ),
                  _iconPadding,
                ],
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
              ),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
                Global.itemsModel!.updateItem(item.id, starred: !item.starred);
              },
            ),
            MyActionSheetAction(
              child: Row(
                children: [
                  Icon(CupertinoIcons.arrow_up),
                  _actionLabel(S.of(context).markAbove),
                  _iconPadding,
                ],
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
              ),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
                Global.itemsModel!.markAllRead(
                  getFeed().effectiveSourceIds,
                  date: item.date,
                  before: false,
                );
              },
            ),
            MyActionSheetAction(
              child: Row(
                children: [
                  Icon(CupertinoIcons.arrow_down),
                  _actionLabel(S.of(context).markBelow),
                  _iconPadding,
                ],
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
              ),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
                Global.itemsModel!.markAllRead(
                  getFeed().effectiveSourceIds,
                  date: item.date,
                );
              },
            ),
            MyActionSheetAction(
              child: Row(
                children: [
                  Icon(CupertinoIcons.share),
                  _actionLabel(S.of(context).share),
                  _iconPadding,
                ],
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
              ),
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pop();
                final media = MediaQuery.of(context);
                SharePlus.instance.share(
                  ShareParams(
                    text: "${item.title}\n${item.link}",
                    sharePositionOrigin: Rect.fromLTWH(
                      160,
                      media.size.height - media.padding.bottom,
                      0,
                      0,
                    ),
                  ),
                );
              },
            ),
          ],
          cancelButton: MyActionSheetAction(
            child: Text(S.of(context).cancel),
            onPressed: () {
              Navigator.of(context, rootNavigator: true).pop();
            },
          ),
        );
        return sheet;
      },
    );
  }

  Widget _searchTitle() {
    final keyword = getFeed().search;
    // Tappable to clear — the user can always see and undo the search.
    return GestureDetector(
      onTap: _clearSearch,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              '${S.of(context).search}: $keyword',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Icon(CupertinoIcons.clear_circled, size: 15),
          ),
        ],
      ),
    );
  }

  Widget _titleFromFilter() => Consumer<FeedsModel>(
    builder: (context, feedsModel, child) {
      String text;
      switch (getFeed().filterType) {
        case FilterType.Unread:
          text = S.of(context).unread;
          break;
        case FilterType.Starred:
          text = S.of(context).starred;
          break;
        default:
          text = S.of(context).all;
          break;
      }
      return Text(text, overflow: TextOverflow.ellipsis);
    },
  );

  @override
  Widget build(BuildContext context) {
    final String? title = ModalRoute.of(context)!.settings.arguments as String?;
    final titleWidget = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Container(
            constraints: BoxConstraints(
              maxWidth: Global.isTablet(context)
                  ? 260
                  : MediaQuery.of(context).size.width - 60,
            ),
            child: Consumer<FeedsModel>(
              builder: (context, feedsModel, child) =>
                  getFeed().search.isNotEmpty
                      ? _searchTitle()
                      : (title == null
                          ? _titleFromFilter()
                          : Consumer<FeedsModel>(
                              builder: (context, feedsModel, child) {
                                final filter = getFeed().filterType;
                                final suffix = filter == FilterType.Unread
                                    ? ' · ${S.of(context).unread}'
                                    : filter == FilterType.Starred
                                        ? ' · ${S.of(context).starred}'
                                        : '';
                                return Text('$title$suffix',
                                    overflow: TextOverflow.ellipsis);
                              },
                            )),
            ),
          ),
        ),
        Consumer<SourcesModel>(
          builder: (context, sourcesModel, child) {
            var sources = sourcesModel
                .getSources()
                .where((source) => getFeed().includesSource(source.id));
            var count = sources.fold(0, (dynamic c, s) => c + s.unreadCount);
            if (count > 0) {
              return Padding(
                padding: EdgeInsets.only(left: 4),
                child: Badge(count, color: AppColors.accent),
              );
            }
            return Container();
          },
        ),
      ],
    );
    final navigationBar = ReaderSliverNavigationBar(
      CupertinoSliverNavigationBar(
        stretch: false,
        heroTag: title != null ? "source" : "all",
        transitionBetweenRoutes: true,
        backgroundColor: readerBarColor(context),
        border: readerBarBorder(context),
        largeTitle: titleWidget,
        padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Direct search entry: full-text across title, snippet and body.
            // On the home feed this searches all visible sources; on a source
            // page it scopes to that source. Previously search was buried two
            // levels deep in the filter sheet.
            CupertinoButton(
              padding: EdgeInsets.zero,
              child: Icon(
                CupertinoIcons.search,
                semanticLabel: S.of(context).search,
              ),
              onPressed: _editSearchKeyword,
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              child: Icon(
                CupertinoIcons.checkmark_circle,
                semanticLabel: S.of(context).markAll,
              ),
              onPressed: _openMarkAllModal,
            ),
            Consumer<FeedsModel>(
              builder: (context, feedsModel, child) {
                var feed = getFeed();
                return CupertinoButton(
                  padding: EdgeInsets.zero,
                  child: Icon(
                    (feed.filterType != FilterType.All ||
                            feed.search.length > 0)
                        ? CupertinoIcons.line_horizontal_3_decrease_circle_fill
                        : CupertinoIcons.line_horizontal_3_decrease_circle,
                    semanticLabel: S.of(context).filter,
                  ),
                  onPressed: _openFilterModal,
                );
              },
            ),
          ],
        ),
      ),
    );
    final subscriptionList = Consumer<FeedsModel>(
      builder: (context, feedsModel, child) {
        var feed = getFeed();
        // Restore the saved scroll position once the first page is loaded.
        if (feed.initialized && !_restored && _scrollKey != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _restoreScroll());
        }
        return ValueListenableBuilder<ArticleSelection?>(
          valueListenable: ArticlePage.selection,
          builder: (context, selection, child) {
            final selectedId = identical(selection?.feed, feed)
                ? selection?.itemId
                : null;
            return SliverList(
              key: _sliverKey,
              delegate: SliverChildBuilderDelegate((content, index) {
                final selected =
                    selectedId != null && feed.iids[index] == selectedId;
                final nextSelected =
                    selectedId != null &&
                    index + 1 < feed.iids.length &&
                    feed.iids[index + 1] == selectedId;
                return Selector2<
                  ItemsModel,
                  SourcesModel,
                  Tuple2<RSSItem, RSSSource?>?
                >(
                  selector: (context, itemsModel, sourcesModel) {
                    // A stale iid (its row removed by a source delete or a
                    // retention sweep) must not dereference null here: that
                    // crashed the whole list.
                    final item = itemsModel.getItem(feed.iids[index]);
                    if (item == null) return null;
                    return Tuple2(item, sourcesModel.getSource(item.source));
                  },
                  builder: (context, tuple, child) {
                    if (tuple == null) return const SizedBox.shrink();
                    return ArticleItem(
                      tuple.item1,
                      tuple.item2,
                      _openActionSheet,
                      selected: selected,
                      hideSeparator: selected || nextSelected,
                      searchKeyword: feed.search,
                    );
                  },
                );
              }, childCount: feed.iids.length,
                  // Rows keep no state worth preserving while off-screen.
                  addAutomaticKeepAlives: false),
            );
          },
        );
      },
    );
    final loadMoreIndicator = Consumer<FeedsModel>(
      builder: (context, feedsModel, child) {
        var feed = getFeed();
        return SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: feed.allLoaded
                  ? (feed.iids.isEmpty && feed.search.isNotEmpty)
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Icon(
                              CupertinoIcons.search,
                              size: 32,
                              color: CupertinoColors.tertiaryLabel
                                  .resolveFrom(context),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              S.of(context).searchNoResults,
                              style: TextStyle(
                                fontSize: 15,
                                color: CupertinoColors.secondaryLabel
                                    .resolveFrom(context),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              S.of(context).searchNoResultsHint,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: CupertinoColors.tertiaryLabel
                                    .resolveFrom(context),
                              ),
                            ),
                            const SizedBox(height: 8),
                            CupertinoButton(
                              padding: EdgeInsets.zero,
                              child: Text(S.of(context).clearSearch),
                              onPressed: () {
                                feed.performSearch('');
                                _onScrollTop();
                              },
                            ),
                          ],
                        )
                      : feed.iids.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 24, vertical: 16),
                              child: Column(
                                children: [
                                  Text(
                                    S.of(context).noArticlesEmpty,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: CupertinoColors.tertiaryLabel
                                          .resolveFrom(context),
                                    ),
                                  ),
                                  CupertinoButton(
                                    child: Text(S.of(context).addSource),
                                    onPressed: () =>
                                        Navigator.of(context).pushNamed(
                                            '/settings/sources'),
                                  ),
                                ],
                              ),
                            )
                          : Text(
                              S.of(context).allLoaded,
                              style: TextStyle(
                                color: CupertinoColors.tertiaryLabel.resolveFrom(
                                  context,
                                ),
                              ),
                            )
                  : feed.loading
                      ? CupertinoActivityIndicator()
                      : const SizedBox(height: 24),
            ),
          ),
        );
      },
    );
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ReaderListScrollbar(
        controller: _scrollController,
        topInset: navigationBar.persistentHeight(context),
        slivers: [
          navigationBar,
          SyncControl(),
          subscriptionList,
          loadMoreIndicator,
        ],
      ),
    );
  }
}
