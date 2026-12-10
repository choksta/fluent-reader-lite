import 'package:fluent_reader_lite/models/item.dart';
import 'package:fluent_reader_lite/utils/store.dart';

/// Keyword blocklist applied at ingest. Matching items are marked read (not
/// deleted) so they stay searchable but leave the unread flow — the same
/// non-destructive approach FreshRSS uses for "mark as read" filters.
abstract class KeywordFilter {
  static List<RegExp>? _cache;
  static List<String>? _cacheSource;

  /// Compile the stored patterns once and reuse until the list changes.
  static List<RegExp> get _patterns {
    final keywords = Store.getBlockKeywords();
    if (_cache != null && _cacheSource != null && _listEquals(_cacheSource!, keywords)) {
      return _cache!;
    }
    _cacheSource = keywords;
    _cache = keywords
        .map((k) => k.trim())
        .where((k) => k.isNotEmpty)
        .map((k) {
          try {
            return RegExp(k, caseSensitive: false);
          } catch (_) {
            // A bad regex must not break fetching; treat it as a literal.
            return RegExp(RegExp.escape(k), caseSensitive: false);
          }
        })
        .toList();
    return _cache!;
  }

  /// True if the item's title or snippet matches any blocklist pattern.
  static bool matches(RSSItem item) {
    final patterns = _patterns;
    if (patterns.isEmpty) return false;
    final haystack = '${item.title}\n${item.snippet}';
    for (final p in patterns) {
      if (p.hasMatch(haystack)) return true;
    }
    return false;
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
