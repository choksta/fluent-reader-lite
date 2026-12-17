import 'dart:async';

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
  String? _scrollKey;
  RSSFeed? _feedRef;
  bool _restoring = false;
  bool _restored = false;
  Timer? _saveTimer;

  void _onScrollTop() {
    var expectedCanPop = widget.scrollTopNotifier.index == 1;
    if (expectedCanPop == Navigator.of(context).canPop()) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          curve: Curves.easeOut,
          duration: AppMotion.slide,
        );
      }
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

  void _saveScroll() {
    if (_restoring || _scrollKey == null) return;
    if (!_scrollController.hasClients) return;
    Store.setFeedScroll(_scrollKey!, _scrollController.offset);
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
    final target = Store.getFeedScroll(_scrollKey!);
    if (target <= 0) return;
    final feed = _feedRef;
    if (feed == null) return;

    _restoring = true;
    widget.scrollTopNotifier.restoring = true;
    try {
      // Grow the list until the target offset is reachable (or all loaded).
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
    if (!ModalRoute.of(context)!.isCurrent ||
        !feed.initialized ||
        feed.loading ||
        feed.allLoaded) {
      return true;
    }
    if (scrollInfo.metrics.extentAfter == 0.0 &&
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
              isDestructiveAction: true,
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.search,
                    color: CupertinoColors.destructiveRed,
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
                          : Text(title, overflow: TextOverflow.ellipsis)),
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
                  ? Text(
                      S.of(context).allLoaded,
                      style: TextStyle(
                        color: CupertinoColors.tertiaryLabel.resolveFrom(
                          context,
                        ),
                      ),
                    )
                  : CupertinoActivityIndicator(),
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
