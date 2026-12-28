import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';

import 'package:fluent_reader_lite/models/item.dart';
import 'package:fluent_reader_lite/models/service.dart';
import 'package:fluent_reader_lite/models/source.dart';
import 'package:fluent_reader_lite/utils/feed_parser.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:http/http.dart' as http;
import 'package:tuple/tuple.dart';
import 'package:xml/xml.dart' as xml;

/// A local-only service handler. No account is required: RSS/Atom sources are
/// stored in the local SQLite database and fetched directly over HTTP.
/// RSSHub addresses are ordinary URLs that return RSS/Atom, so they work too.
class LocalServiceHandler extends ServiceHandler {
  static const _userAgent =
      "Mozilla/5.0 (compatible; FluentReaderLite/1.1; +https://github.com/yang991178/fluent-reader-lite)";
  static const _keyFetchLimit = "localFetchLimit";

  /// Reused across requests so TCP/TLS connections are pooled instead of
  /// re-handshaking on every refresh (a big win with many sources or on
  /// high-latency networks).
  static http.Client _client = http.Client();

  /// Drop pooled connections when the app backgrounds: the OS/NAT silently
  /// kills idle sockets, and reusing one after resume hung the first refresh
  /// until the request timeout. A fresh client reconnects immediately.
  static void resetClient() {
    _client.close();
    _client = http.Client();
  }

  /// Bumped by [abortFetch]; a fetch loop seeing a newer generation stops
  /// issuing requests and drops results that arrive after the abort.
  int _fetchGeneration = 0;

  /// Abort the fetch in progress: closing the client fails hanging requests
  /// immediately (a pull-to-refresh must not wait out a dead socket's request
  /// timeout) and the generation change stops the remaining sources.
  void abortFetch() {
    _fetchGeneration++;
    resetClient();
  }

  /// A manual pull-to-refresh sets [forceFetch] to bypass the per-source
  /// [RSSSource.refreshMinutes] throttling window.
  static const _concurrency = 6;

  /// Set by SyncModel for manual refreshes so all sources are rechecked.
  /// Also disables conditional headers (a manual refresh must get a fresh
  /// 200; a stale CDN ETag would otherwise answer 304 and fetch nothing).
  bool forceFetch = false;

  /// Set by SyncModel for resume / cold-start syncs: bypasses the per-source
  /// [RSSSource.refreshMinutes] throttle so the resume refresh is never a
  /// no-op, but keeps the ETag / Last-Modified conditional headers so an
  /// unchanged feed answers 304 (cheap, and no full re-download).
  bool bypassThrottle = false;

  /// True when this sync actually issued at least one network request.
  /// SyncModel uses it to avoid advancing `lastSynced` on a no-op sync where
  /// every source was skipped by the throttle — otherwise the apparent sync
  /// time keeps moving forward and delays the next real refresh.
  bool lastFetchIssuedRequest = false;

  /// True when at least one source returned a usable response (a parsed 2xx
  /// or a 304) during this sync. SyncModel only advances `lastSynced` when
  /// this is set: an all-failed sync (e.g. sockets dead after a long
  /// background) must not restart the 10-minute resume gate.
  bool lastFetchSucceeded = false;

  /// Number of sources that threw during this sync. Callers that add a single
  /// source can use this to tell "saved but fetch failed" from "loaded fine".
  int lastFailedSources = 0;

  /// Per-sync progress for UI (source-level refresh feedback).
  int fetchTotal = 0;
  int fetchDone = 0;
  final Set<String> failedSourceIds = <String>{};
  void Function()? onFetchProgress;

  @override
  void remove() {
    super.remove();
    // Keep sources and articles; removing the "service" just leaves local mode.
    Global.service = null;
  }

  void persist() {
    Store.sp.setInt(StoreKeys.SYNC_SERVICE, SyncService.Local.index);
    Global.service = this;
  }

  @override
  Future<bool> validate() async => true;

  Future<http.Response> _get(
    String url, {
    String? etag,
    String? lastModified,
  }) {
    final headers = <String, String>{
      "user-agent": _userAgent,
      "accept":
          "application/rss+xml, application/atom+xml, application/xml, text/xml, */*",
    };
    // Conditional request: let the server reply 304 when nothing changed.
    // A manual force refresh MUST skip this — otherwise a stale ETag/CDN
    // entry returns 304 and the refresh silently fetches nothing, even though
    // the feed has new content (a browser visit works because it sends no
    // validators). Without validators the server returns a full 200 response.
    if (!forceFetch) {
      if (etag != null && etag.isNotEmpty) headers["if-none-match"] = etag;
      if (lastModified != null && lastModified.isNotEmpty) {
        headers["if-modified-since"] = lastModified;
      }
    }
    return _client
        .get(Uri.parse(url), headers: headers)
        .timeout(const Duration(seconds: 10));
  }

  /// Fetch one feed and return its channel/feed title. Throws on errors.
  Future<String> probeTitle(String url) async {
    final response = await _get(url);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception("HTTP ${response.statusCode}");
    }
    final doc = xml.XmlDocument.parse(_decode(response));
    final title = textOf(doc.rootElement, ["title"]);
    if (title != null && title.trim().isNotEmpty) return title.trim();
    throw Exception("Not a valid RSS/Atom feed (no title)");
  }

  String _decode(http.Response response) {
    // Most modern feeds are UTF-8. allowMalformed tolerates minor encoding
    // inconsistencies (e.g. an isolated GB2312 feed) instead of crashing.
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  @override
  Future<Tuple2<List<RSSSource>?, Map<String?, List<String?>>>> getSources() async {
    final maps = await Global.db!.query("sources");
    final sources = maps.map<RSSSource>((m) => RSSSource.fromMap(m)).toList();
    final groups = Store.getGroups().map(
          (k, v) => MapEntry<String?, List<String?>>(k, List<String?>.from(v)),
        );
    return Tuple2(sources, groups);
  }

  /// Fetch every source with a continuous pool of [_concurrency] workers and
  /// hand each finished source's items to [onItems] right away (serialized),
  /// so the feed shows a fast source's articles instead of waiting for the
  /// slowest one. The old fixed batches also made a single slow source block
  /// the next batch from even starting.
  Future<void> fetchItemsIncremental(
    Future<void> Function(List<RSSItem> items) onItems,
  ) async {
    lastFetchIssuedRequest = false;
    lastFetchSucceeded = false;
    lastFailedSources = 0;
    final generation = ++_fetchGeneration;
    fetchTotal = 0;
    fetchDone = 0;
    failedSourceIds.clear();
    final sourceMaps = await Global.db!.query("sources");
    if (generation != _fetchGeneration) return;
    fetchTotal = sourceMaps.length;
    onFetchProgress?.call();
    final limit = Store.sp.getInt(_keyFetchLimit) ?? 100;

    var chain = Future<void>.value();
    void enqueue(List<RSSItem> items) {
      if (items.isEmpty || generation != _fetchGeneration) return;
      // Sort per source so the in-memory feed insertion stays date-ordered.
      final sorted = List<RSSItem>.of(items)
        ..sort((a, b) => b.date.compareTo(a.date));
      chain = chain.then((_) => onItems(sorted));
    }

    var next = 0;
    Future<void> worker() async {
      while (next < sourceMaps.length) {
        if (generation != _fetchGeneration) return;
        final map = sourceMaps[next++];
        final list = await _fetchSource(map, limit);
        fetchDone++;
        onFetchProgress?.call();
        enqueue(list);
      }
    }

    final workers = sourceMaps.length < _concurrency
        ? sourceMaps.length
        : _concurrency;
    await Future.wait(List.generate(workers, (_) => worker()));
    await chain;
  }

  @override
  Future<List<RSSItem>> fetchItems() async {
    final result = <RSSItem>[];
    await fetchItemsIncremental((items) async {
      result.addAll(items);
    });
    // Each source is already capped at [limit] by parseFeed; do NOT truncate
    // the merged list globally, or articles from older sources are silently
    // dropped when many sources are subscribed.
    result.sort((a, b) => b.date.compareTo(a.date));
    return result;
  }

  /// Fetch a single source with per-source throttle and conditional request.
  Future<List<RSSItem>> _fetchSource(
    Map<String, dynamic> map,
    int limit,
  ) async {
    var needsBroadcast = false;

    try {
      // Keep source decoding and throttle math inside the try: a malformed
      // row must skip just this source, not bubble out of Future.wait and
      // abort the whole sync (the promise of the catch below).
      final source = RSSSource.fromMap(map);
      final lastFetched = map["lastFetched"] as int? ?? 0;
      final etag = map["etag"] as String?;
      final lastModified = map["lastModified"] as String?;

      // Throttle: skip sources fetched recently unless this is a manual
      // refresh or a resume sync. refreshMinutes == 0 means "every sync".
      if (!forceFetch &&
          !bypassThrottle &&
          lastFetched > 0 &&
          source.refreshMinutes > 0) {
        final elapsed = DateTime.now().difference(
          DateTime.fromMillisecondsSinceEpoch(lastFetched),
        ).inMinutes;
        if (elapsed < source.refreshMinutes) return const <RSSItem>[];
      }

      // A request is about to go out — mark this sync as real so SyncModel
      // can advance lastSynced. Throttled-out sources return above.
      lastFetchIssuedRequest = true;
      final response = await _get(
        source.url,
        etag: etag,
        lastModified: lastModified,
      );
      // 304 Not Modified: the server confirmed no new content. Update the
      // timestamp only and skip parsing/transfer entirely.
      if (response.statusCode == 304) {
        lastFetchSucceeded = true;
        await _updateFetchMeta(source.id, DateTime.now(), etag, lastModified);
        return const <RSSItem>[];
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        failedSourceIds.add(source.id);
        return const <RSSItem>[];
      }

      // Parse the feed in a background isolate: a sync while the user is
      // scrolling must not parse XML/HTML for every source on the UI thread.
      final xmlText = _decode(response);
      final sourceId = source.id;
      final parsed = await Isolate.run(
        () => parseFeed(xmlText, sourceId, limit),
      );
      lastFetchSucceeded = true;

      final existingRows = await Global.db!.query(
        "items",
        columns: ["iid", "date"],
        where: "source = ?",
        whereArgs: [source.id],
      );
      final existingDates = <String, int>{
        for (final r in existingRows) r["iid"] as String: r["date"] as int,
      };
      final fresh = <RSSItem>[];
      final dateFixes = <String, int>{};
      for (final item in parsed) {
        final stored = existingDates[item.id];
        if (stored == null) {
          fresh.add(item);
        } else if (stored != item.date.millisecondsSinceEpoch) {
          // Self-heal timestamps that were stored wrong by an earlier date
          // parser, without altering the user's read/starred state. Collected
          // and written as one batch below instead of one query per item.
          dateFixes[item.id] = item.date.millisecondsSinceEpoch;
          final cached = Global.itemsModel!.getItem(item.id);
          if (cached != null) cached.date = item.date;
          needsBroadcast = true;
        }
      }
      if (dateFixes.isNotEmpty) {
        final fixBatch = Global.db!.batch();
        dateFixes.forEach((iid, ms) {
          fixBatch.update("items", {"date": ms},
              where: "iid = ?", whereArgs: [iid]);
        });
        await fixBatch.commit(noResult: true);
      }

      if (needsBroadcast) Global.feedsModel!.broadcast();

      // Persist the new validators for the next conditional request.
      await _updateFetchMeta(
        source.id,
        DateTime.now(),
        response.headers["etag"],
        response.headers["last-modified"],
      );
      return fresh;
    } catch (exp) {
      // One broken source must not block the rest.
      lastFailedSources += 1;
      failedSourceIds.add(map["sid"] as String? ?? map["url"] as String? ?? "");
      // `source` may not have been decoded yet — use the raw map, which is
      // always in scope, so a malformed row is still logged.
      print("Local feed ${map["url"]}: $exp");
      return const <RSSItem>[];
    }
  }

  Future<void> _updateFetchMeta(
    String sid,
    DateTime fetched,
    String? etag,
    String? lastModified,
  ) async {
    // Mirror into the in-memory source: edits (rename, openTarget, hidden,
    // favicon) later write a cloned object back wholesale, which would
    // otherwise restore stale etag/lastFetched values and lose conditional
    // requests until the next sync.
    final mem = Global.sourcesModel?.getSource(sid);
    if (mem != null) {
      mem.lastFetched = fetched.millisecondsSinceEpoch;
      mem.etag = etag;
      mem.lastModified = lastModified;
    }
    await Global.db!.update(
      "sources",
      {
        "lastFetched": fetched.millisecondsSinceEpoch,
        "etag": etag,
        "lastModified": lastModified,
      },
      where: "sid = ?",
      whereArgs: [sid],
    );
  }

  @override
  Future<Tuple2<Set<String>, Set<String>>?> syncItems() async {
    // The local DB is the source of truth. Returning the full local unread and
    // starred sets makes ItemsModel.syncItems() a no-op instead of clearing them.
    final rows = await Global.db!.query(
      "items",
      columns: ["iid", "hasRead", "starred"],
      where: "hasRead = 0 OR starred = 1",
    );
    final unread = HashSet<String>();
    final starred = HashSet<String>();
    for (final row in rows) {
      final id = row["iid"] as String;
      if (row["hasRead"] == 0) unread.add(id);
      if (row["starred"] == 1) starred.add(id);
    }
    return Tuple2(unread, starred);
  }

  // Read/star changes are already persisted locally by ItemsModel.
  @override
  Future<void> markAllRead(Set<String?> sids, DateTime? date, bool before) async {}

  @override
  Future<void> markRead(RSSItem item) async {}

  @override
  Future<void> markUnread(RSSItem item) async {}

  @override
  Future<void> star(RSSItem item) async {}

  @override
  Future<void> unstar(RSSItem item) async {}
}
