import 'package:fluent_reader_lite/models/item.dart';
import 'package:fluent_reader_lite/utils/store.dart';

/// Keyword blocklist applied at ingest. Matching items are marked read (not
/// deleted) so they stay searchable but leave the unread flow — the same
/// non-destructive approach FreshRSS uses for "mark as read" filters.
abstract class KeywordFilter {
  static List<RegExp>? _cache;
  static bool _dirty = true;

  /// Call after the stored keyword list changes so the next match recompiles.
  ///
  /// The previous version re-read and re-decoded SharedPreferences on *every*
  /// `matches()` call, which meant one JSON decode per fetched article — a
  /// hundred decodes for a hundred-item fetch.
  static void invalidate() => _dirty = true;

  /// Compile the stored patterns once and reuse until the list changes.
  static List<RegExp> get _patterns {
    final cached = _cache;
    if (cached != null && !_dirty) return cached;
    _dirty = false;
    _cache = Store.getBlockKeywords()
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
}
