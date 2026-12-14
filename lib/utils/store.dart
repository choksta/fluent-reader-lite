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
  static const SCROLL_READ = "scrollRead";
  static const SWIPE_NAV = "swipeNav";
  static const READ_POSITIONS = "readPositions";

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
    if (previous != null && (previous - fraction).abs() < 0.01) return;
    if (fraction <= 0.01 || fraction >= 0.995) {
      // At the very start or end there is nothing useful to resume.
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

  // ---- Feed list scroll memory ----
  // Stored per feed key ("all" or the joined source ids) as a pixel offset.
  static const _feedScrollKey = "feedScroll";

  static Map<String, double> _feedScrollAll() {
    final stored = sp.getString(_feedScrollKey);
    if (stored == null) return <String, double>{};
    try {
      final parsed = jsonDecode(stored) as Map<String, dynamic>;
      return parsed.map((k, v) => MapEntry(k, (v as num).toDouble()));
    } catch (_) {
      return <String, double>{};
    }
  }

  static double getFeedScroll(String key) {
    return _feedScrollAll()[key] ?? 0;
  }

  static void setFeedScroll(String key, double offset) {
    final all = _feedScrollAll();
    if (offset <= 1) {
      all.remove(key);
    } else {
      all[key] = offset;
    }
    sp.setString(_feedScrollKey, jsonEncode(all));
  }

  static String getErrorLog() {
    return sp.getString(StoreKeys.ERROR_LOG) ?? "";
  }
  static void setErrorLog(String value) {
    sp.setString(StoreKeys.ERROR_LOG, value);
  }
}
