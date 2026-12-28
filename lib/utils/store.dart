import 'dart:convert';

import 'package:fluent_reader_lite/models/global_model.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract class StoreKeys {
  static const GROUPS = "groups";
  static const ERROR_LOG = "errorLog";
  static const UNCATEGORIZED = "uncategorized";
  static const UNREAD_SUBS_ONLY = "unreadSubsOnly";
 
  // General
  static const THEME = "theme";
  static const LOCALE = "locale";
  static const KEEP_ITEMS_DAYS = "keepItemsD";
  static const SYNC_ON_START = "syncOnStart";
  static const IN_APP_BROWSER = "inAppBrowser";
  static const TEXT_SCALE = "textScale";

  // Feed preferences
  static const FEED_FILTER_ALL = "feedFilterA";
  static const FEED_FILTER_SOURCE = "feedFilterS";
  static const SHOW_THUMB = "showThumb";
  static const SHOW_SNIPPET = "showSnippet";
  static const DIM_READ = "dimRead";
  static const FEED_SWIPE_R = "feedSwipeR";
  static const FEED_SWIPE_L = "feedSwipeL";
  static const UNREAD_SOURCE_TIP = "unreadSourceTip";
  static const BLOCK_KEYWORDS = "blockKeywords";
  static const SEARCH_HISTORY = "searchHistory";

  // Reading preferences
  static const ARTICLE_FONT_SIZE = "articleFontSize";
  static const ARTICLE_FOCUS_MODE = "articleFocusMode";
  static const ARTICLE_LINE_HEIGHT = "articleLineHeight";
  static const ARTICLE_MARGIN = "articleMargin";
  static const ARTICLE_JUSTIFY = "articleJustify";
  static const ARTICLE_SERIF = "articleSerif";
  static const SCROLL_READ = "scrollRead";
  static const SWIPE_NAV = "swipeNav";
  static const READ_POSITIONS = "readPositions";

  // Background updates
  static const BG_CHECK = "bgCheck";

  // Syncing
  static const SYNC_SERVICE = "syncService";
  static const LAST_SYNCED = "lastSynced";
  static const LAST_SYNC_SUCCESS = "lastSyncSuccess";
  static const LAST_ID = "lastId";
  static const ENDPOINT = "endpoint";
  static const USERNAME = "username";
  static const PASSWORD = "password";
  static const API_ID = "apiId";
  static const API_KEY = "apiKey";
  static const FETCH_LIMIT = "fetchLimit";
  static const FEVER_INT_32 = "feverInt32";
  static const LAST_FETCHED = "lastFetched";
  static const AUTH = "auth";
  static const USE_INT_64 = "useInt64";
  static const INOREADER_REMOVE_AD = "inoRemoveAd";
}

class Store {
  // Initialized in main.dart
  static late SharedPreferences sp;

  static Locale? getLocale() {
    if (!sp.containsKey(StoreKeys.LOCALE)) return null;
    var localeString = sp.getString(StoreKeys.LOCALE)!;
    var splitted = localeString.split('_');
    if (splitted.length > 1) {
      return Locale(splitted[0], splitted[1]);
    } else {
      return Locale(localeString);
    }
  }

  static void setLocale(Locale? locale) {
    if (locale == null) sp.remove(StoreKeys.LOCALE);
    else sp.setString(StoreKeys.LOCALE, locale.toString());
  }

  static ThemeSetting getTheme() {
    return sp.containsKey(StoreKeys.THEME) 
    ? ThemeSetting.values[sp.getInt(StoreKeys.THEME)!]
    : ThemeSetting.Default;
  }

  static void setTheme(ThemeSetting theme) {
    sp.setInt(StoreKeys.THEME, theme.index);
  }

  static Map<String?, List<String>> getGroups() {
    var groups = sp.getString(StoreKeys.GROUPS);
    if (groups == null) return Map();
    Map<String?, List<String>> result = Map();
    var parsed = jsonDecode(groups);
    for (var key in parsed.keys) {
      result[key] = List.castFrom(parsed[key]);
    }
    return result;
  }

  static void setGroups(Map<String?, List<String?>> groups) {
    sp.setString(StoreKeys.GROUPS, jsonEncode(groups));
  }

  static List<String>? getUncategorized() {
    final stored = sp.getString(StoreKeys.UNCATEGORIZED);
    if (stored == null) return null;
    final parsed = jsonDecode(stored);
    return List.castFrom(parsed);
  }

  static void setUncategorized(List<String>? value) {
    if (value == null) {
      sp.remove(StoreKeys.UNCATEGORIZED);
    } else {
      sp.setString(StoreKeys.UNCATEGORIZED, jsonEncode(value));
    }
  }

  static List<String> getBlockKeywords() {
    final stored = sp.getString(StoreKeys.BLOCK_KEYWORDS);
    if (stored == null) return <String>[]; // growable: callers mutate it
    return List<String>.from(jsonDecode(stored));
  }

  static void setBlockKeywords(List<String> value) {
    if (value.isEmpty) {
      sp.remove(StoreKeys.BLOCK_KEYWORDS);
    } else {
      sp.setString(StoreKeys.BLOCK_KEYWORDS, jsonEncode(value));
    }
  }

  static const int searchHistoryLimit = 10;

  static List<String> getSearchHistory() {
    final stored = sp.getString(StoreKeys.SEARCH_HISTORY);
    if (stored == null) return <String>[];
    return List<String>.from(jsonDecode(stored));
  }

  /// Most-recent-first, de-duplicated, capped at [searchHistoryLimit].
  static void addSearchHistory(String keyword) {
    final history = getSearchHistory();
    history.remove(keyword);
    history.insert(0, keyword);
    if (history.length > searchHistoryLimit) {
      history.removeRange(searchHistoryLimit, history.length);
    }
    sp.setString(StoreKeys.SEARCH_HISTORY, jsonEncode(history));
  }

  static void clearSearchHistory() {
    sp.remove(StoreKeys.SEARCH_HISTORY);
  }

  static int getArticleFontSize() {
    return sp.getInt(StoreKeys.ARTICLE_FONT_SIZE) ?? 16;
  }
  static void setArticleFontSize(int value) {
    sp.setInt(StoreKeys.ARTICLE_FONT_SIZE, value);
  }

  static double getArticleLineHeight() {
    return sp.getDouble(StoreKeys.ARTICLE_LINE_HEIGHT) ?? 1.6;
  }
  static void setArticleLineHeight(double value) {
    sp.setDouble(StoreKeys.ARTICLE_LINE_HEIGHT, value);
  }

  static int getArticleMargin() {
    return sp.getInt(StoreKeys.ARTICLE_MARGIN) ?? 24;
  }
  static void setArticleMargin(int value) {
    sp.setInt(StoreKeys.ARTICLE_MARGIN, value);
  }

  static bool getArticleJustify() {
    return sp.getBool(StoreKeys.ARTICLE_JUSTIFY) ?? false;
  }
  static void setArticleJustify(bool value) {
    sp.setBool(StoreKeys.ARTICLE_JUSTIFY, value);
  }

  static bool getArticleSerif() {
    return sp.getBool(StoreKeys.ARTICLE_SERIF) ?? false;
  }
  static void setArticleSerif(bool value) {
    sp.setBool(StoreKeys.ARTICLE_SERIF, value);
  }

  static bool getBgCheck() {
    return sp.getBool(StoreKeys.BG_CHECK) ?? true;
  }
  static void setBgCheck(bool value) {
    sp.setBool(StoreKeys.BG_CHECK, value);
  }

  static bool getScrollRead() {
    return sp.getBool(StoreKeys.SCROLL_READ) ?? false;
  }
  static void setScrollRead(bool value) {
    sp.setBool(StoreKeys.SCROLL_READ, value);
  }

  static bool getSwipeNav() {
    return sp.getBool(StoreKeys.SWIPE_NAV) ?? true;
  }
  static void setSwipeNav(bool value) {
    sp.setBool(StoreKeys.SWIPE_NAV, value);
  }

  // Reading positions are kept as a fraction (0..1) of article scroll so they
  // survive font-size changes. Stored as a JSON map capped to recent items.
  static const _maxReadPositions = 500;

  static Map<String, double> _readPositions() {
    final stored = sp.getString(StoreKeys.READ_POSITIONS);
    if (stored == null) return <String, double>{};
    try {
      final parsed = jsonDecode(stored) as Map<String, dynamic>;
      return parsed.map((k, v) => MapEntry(k, (v as num).toDouble()));
    } catch (_) {
      return <String, double>{};
    }
  }

  static double getReadPosition(String iid) {
    return _readPositions()[iid] ?? 0;
  }

  static void setReadPosition(String iid, double fraction) {
    final positions = _readPositions();
    // The reader reports every 400ms while scrolling. Re-encoding the whole
    // table and writing it to disk for a 0.2% change is pure jank, so ignore
    // sub-threshold nudges.
    final previous = positions[iid];
    final atEdge = fraction <= 0.01 || fraction >= 0.995;
    // Resolve the edge case before the jank threshold: a move from 0.99 to
    // 1.0 is under 0.01 but must still clear the saved position.
    if (!atEdge && previous != null && (previous - fraction).abs() < 0.01) {
      return;
    }
    if (atEdge) {
      // At the very start or end there is nothing useful to resume.
      if (previous == null) return;
      positions.remove(iid);
    } else {
      positions.remove(iid);
      positions[iid] = fraction;
    }
    while (positions.length > _maxReadPositions) {
      positions.remove(positions.keys.first);
    }
    sp.setString(StoreKeys.READ_POSITIONS, jsonEncode(positions));
  }

  /// Drop stored positions for articles that were deleted or expired. Also
  /// removes the raw-webpage entries ("raw:<iid>").
  static void removeReadPositions(Iterable<String> iids) {
    final positions = _readPositions();
    var changed = false;
    for (final iid in iids) {
      if (positions.remove(iid) != null) changed = true;
      if (positions.remove('raw:$iid') != null) changed = true;
    }
    if (changed) sp.setString(StoreKeys.READ_POSITIONS, jsonEncode(positions));
  }

  /// Clear all reading memory: article positions and list scroll offsets.
  /// Read/starred state lives in the database and is left untouched.
  static void clearReadingMemory() {
    sp.remove(StoreKeys.READ_POSITIONS);
    sp.remove(_feedScrollKey);
    sp.remove(_pageScrollKey);
  }

  // ---- Feed list scroll memory ----
  // Stored per feed key ("all" or the sorted source ids). The pixel offset is
  // the fallback; the anchor (id of the article at the viewport top + its top
  // offset relative to the viewport, <= 0) lets the restore land on the same
  // article even after new articles were inserted above it.
  static const _feedScrollKey = "feedScroll";

  static Map<String, dynamic> _feedScrollAll() {
    final stored = sp.getString(_feedScrollKey);
    if (stored == null) return <String, dynamic>{};
    try {
      final parsed = jsonDecode(stored) as Map<String, dynamic>;
      return Map<String, dynamic>.from(parsed);
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static FeedScrollPos? getFeedScroll(String key) {
    final entry = _feedScrollAll()[key];
    if (entry is num) {
      // Legacy format: a bare pixel offset.
      return entry > 0 ? FeedScrollPos(pixel: entry.toDouble()) : null;
    }
    if (entry is Map) {
      final pixel = (entry["p"] as num?)?.toDouble() ?? 0;
      return FeedScrollPos(
        pixel: pixel,
        anchor: entry["a"] as String?,
        anchorOffset: (entry["o"] as num?)?.toDouble() ?? 0,
      );
    }
    return null;
  }

  static void setFeedScroll(String key, FeedScrollPos pos) {
    final all = _feedScrollAll();
    if (pos.pixel <= 1) {
      all.remove(key);
    } else {
      all[key] = {
        "p": pos.pixel,
        if (pos.anchor != null) "a": pos.anchor,
        "o": pos.anchorOffset,
      };
    }
    sp.setString(_feedScrollKey, jsonEncode(all));
  }

  // ---- Generic page scroll memory (subscription list) ----
  static const _pageScrollKey = "pageScroll";

  static Map<String, double> _pageScrollAll() {
    final stored = sp.getString(_pageScrollKey);
    if (stored == null) return <String, double>{};
    try {
      final parsed = jsonDecode(stored) as Map<String, dynamic>;
      return parsed.map((k, v) => MapEntry(k, (v as num).toDouble()));
    } catch (_) {
      return <String, double>{};
    }
  }

  static double getPageScroll(String key) => _pageScrollAll()[key] ?? 0;

  static void setPageScroll(String key, double offset) {
    final all = _pageScrollAll();
    if (offset <= 1) {
      all.remove(key);
    } else {
      all[key] = offset;
    }
    sp.setString(_pageScrollKey, jsonEncode(all));
  }

  static String getErrorLog() {
    return sp.getString(StoreKeys.ERROR_LOG) ?? "";
  }
  static void setErrorLog(String value) {
    sp.setString(StoreKeys.ERROR_LOG, value);
  }
}

/// Saved feed scroll state: a pixel fallback plus an anchor article id and its
/// top offset relative to the viewport (negative when partially scrolled past).
class FeedScrollPos {
  final double pixel;
  final String? anchor;
  final double anchorOffset;
  const FeedScrollPos({
    required this.pixel,
    this.anchor,
    this.anchorOffset = 0,
  });
}
