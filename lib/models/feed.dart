import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:tuple/tuple.dart';

import 'item.dart';

enum FilterType { All, Unread, Starred }

const _LOAD_LIMIT = 50;

class RSSFeed {
  bool initialized = false;
  bool loading = false;
  bool allLoaded = false;
  Set<String>? sids;
  List<String?> iids = [];
  FilterType? filterType;
  String search = "";

  /// Search time window in days; 0 = any time. Applies only while searching.
  int searchDays = 0;
  // Cached uppercase form: testItem() runs for every loaded iid on each
  // loadMore() offset scan, so recomputing toUpperCase() per item (and for
  // whole contentText bodies) was wasted work.
  String _upperSearch = "";
  int _loadGeneration = 0;

  RSSFeed({this.sids}) {
    if (sids == null) sids = Set();
    filterType = FilterType.values[Store.sp.getInt(_filterKey) ?? 0];
  }

  String get _filterKey => sids!.length == 0
      ? StoreKeys.FEED_FILTER_ALL
      : StoreKeys.FEED_FILTER_SOURCE;

  bool includesSource(String? sid) => sids!.isNotEmpty
      ? sids!.contains(sid)
      : Global.sourcesModel!.getSource(sid)?.hidden == false;

  // SQLite's UPPER()/LIKE only fold ASCII; keywords outside ASCII are matched
  // in Dart via testItem() instead (SQL then applies only the other filters).
  bool get _searchInDart =>
      search != "" && _upperSearch.codeUnits.any((c) => c > 127);

  Set<String> get effectiveSourceIds => sids!.isNotEmpty
      ? Set.of(sids!)
      : Global.sourcesModel!
            .getSources()
            .where((source) => !source.hidden)
            .map((source) => source.id)
            .toSet();

  Tuple2<String, List<Object>> _getPredicates() {
    List<String> where = ["1 = 1"];
    List<Object> whereArgs = [];
    if (sids!.length > 0) {
      var placeholders = List.filled(sids!.length, "?").join(" , ");
      where.add("source IN ($placeholders)");
      whereArgs.addAll(sids!);
    } else {
      where.add("source IN (SELECT sid FROM sources WHERE hidden = 0)");
    }
    if (filterType == FilterType.Unread) {
      where.add("hasRead = 0");
    } else if (filterType == FilterType.Starred) {
      where.add("starred = 1");
    }
    if (search != "") {
      if (!_searchInDart) {
        // Full-text across title, snippet and the plain-text body. Searching
        // raw `content` matched HTML markup ("p", "class", "href") instead of
        // prose; contentText stores tags stripped at write time.
        where.add(
          "(UPPER(title) LIKE ? ESCAPE '\\' OR UPPER(snippet) LIKE ? ESCAPE '\\' "
          "OR UPPER(contentText) LIKE ? ESCAPE '\\')",
        );
        // Escape LIKE wildcards so a literal % or _ in the query matches itself
        // instead of acting as a wildcard.
        var escaped = _upperSearch
            .replaceAll("\\", "\\\\")
            .replaceAll("%", "\\%")
            .replaceAll("_", "\\_");
        var keyword = "%$escaped%";
        whereArgs.add(keyword);
        whereArgs.add(keyword);
        whereArgs.add(keyword);
      }
      if (searchDays > 0) {
        final cutoff = DateTime.now()
            .subtract(Duration(days: searchDays))
            .millisecondsSinceEpoch;
        where.add("date >= ?");
        whereArgs.add(cutoff);
      }
    }
    return Tuple2(where.join(" AND "), whereArgs);
  }

  bool testItem(RSSItem? item) {
    if (item == null || !includesSource(item.source)) return false;
    if (filterType == FilterType.Unread && item.hasRead) return false;
    if (filterType == FilterType.Starred && !item.starred) return false;
    if (search != "") {
      var keyword = _upperSearch;
      if (item.title.toUpperCase().contains(keyword)) return true;
      if (item.snippet.toUpperCase().contains(keyword)) return true;
      if (item.contentText.toUpperCase().contains(keyword)) return true;
      return false;
    }
    return true;
  }

  Future<List<RSSItem>> _queryPage(
      Tuple2<String, List<Object>> predicates, int offset) async {
    if (_searchInDart) {
      final all = (await Global.db!.query(
        "items",
        orderBy: "date DESC",
        where: predicates.item1,
        whereArgs: predicates.item2,
      )).map((m) => RSSItem.fromMap(m)).where(testItem).toList();
      return all.skip(offset).take(_LOAD_LIMIT).toList();
    }
    return (await Global.db!.query(
      "items",
      orderBy: "date DESC",
      limit: _LOAD_LIMIT,
      offset: offset,
      where: predicates.item1,
      whereArgs: predicates.item2,
    )).map((m) => RSSItem.fromMap(m)).toList();
  }

  Future<void> init() async {
    // A settings change must supersede an in-flight initial or paginated load.
    final generation = ++_loadGeneration;
    loading = true;
    try {
      var predicates = _getPredicates();
      var items = await _queryPage(predicates, 0);
      if (generation != _loadGeneration) return;
      allLoaded = items.length < _LOAD_LIMIT;
      Global.itemsModel!.loadItems(items);
      iids = items.map((i) => i.id).toList();
      initialized = true;
    } finally {
      if (generation == _loadGeneration) {
        loading = false;
        Global.feedsModel!.broadcast();
      }
    }
  }

  Future<void> loadMore() async {
    if (loading || allLoaded) return;
    final generation = _loadGeneration;
    loading = true;
    try {
      var predicates = _getPredicates();
      // Count only rows the page query can actually return. An iid whose item
      // is no longer cached used to be counted anyway, which pushed the offset
      // one row too far and silently dropped the article in between.
      var offset = iids.fold<int>(0, (count, iid) {
        final item = Global.itemsModel!.getItem(iid);
        return item != null && testItem(item) ? count + 1 : count;
      });
      var items = await _queryPage(predicates, offset);
      if (generation != _loadGeneration) return;
      if (items.length < _LOAD_LIMIT) {
        allLoaded = true;
      }
      Global.itemsModel!.loadItems(items);
      // A page fetched while new items were being inserted can overlap the
      // loaded range; skip ids already in the list instead of showing dupes.
      final existing = iids.toSet();
      iids.addAll(items
          .map((i) => i.id)
          .cast<String>()
          .where((id) => !existing.contains(id)));
    } finally {
      if (generation == _loadGeneration) {
        loading = false;
        Global.feedsModel!.broadcast();
      }
    }
  }

  Future<void> setFilter(FilterType filter) async {
    if (filterType == filter && filter == FilterType.All) return;
    filterType = filter;
    Store.sp.setInt(_filterKey, filter.index);
    await init();
  }

  Future<void> performSearch(String keyword) async {
    if (search == keyword && (keyword.isNotEmpty || searchDays == 0)) return;
    if (search != keyword) searchDays = 0;
    search = keyword;
    _upperSearch = keyword.toUpperCase();
    await init();
  }

  Future<void> setSearchDays(int days) async {
    if (searchDays == days) return;
    searchDays = days;
    if (search.isNotEmpty) await init();
  }
}
