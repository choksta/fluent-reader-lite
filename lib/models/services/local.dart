import 'dart:collection';
import 'dart:convert';

import 'package:fluent_reader_lite/models/item.dart';
import 'package:fluent_reader_lite/models/service.dart';
import 'package:fluent_reader_lite/models/source.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:html/dom.dart' show Document;
import 'package:html/parser.dart' as html_parser;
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
  /// until the 20s timeout. A fresh client reconnects immediately.
  static void resetClient() {
    _client.close();
    _client = http.Client();
  }
  /// A manual pull-to-refresh sets [forceFetch] to bypass the per-source
  /// [RSSSource.refreshMinutes] throttling window.
  static const _concurrency = 6;

  /// Set by SyncModel for manual refreshes so all sources are rechecked.
  bool forceFetch = false;

  /// True when this sync actually issued at least one network request.
  /// SyncModel uses it to avoid advancing `lastSynced` on a no-op sync where
  /// every source was skipped by the throttle — otherwise the apparent sync
  /// time keeps moving forward and delays the next real refresh.
  bool lastFetchIssuedRequest = false;

  /// Number of sources that threw during this sync. Callers that add a single
  /// source can use this to tell "saved but fetch failed" from "loaded fine".
  int lastFailedSources = 0;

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
        .timeout(const Duration(seconds: 20));
  }

  /// Fetch one feed and return its channel/feed title. Throws on errors.
  Future<String> probeTitle(String url) async {
    final response = await _get(url);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception("HTTP ${response.statusCode}");
    }
    final doc = xml.XmlDocument.parse(_decode(response));
    final title = _textOf(doc.rootElement, ["title"]);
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

  @override
  Future<List<RSSItem>> fetchItems() async {
    lastFetchIssuedRequest = false;
    lastFailedSources = 0;
    final sourceMaps = await Global.db!.query("sources");
    final limit = Store.sp.getInt(_keyFetchLimit) ?? 100;
    final result = <RSSItem>[];

    // Fetch sources in small parallel batches instead of strictly one-by-one.
    for (var i = 0; i < sourceMaps.length; i += _concurrency) {
      final batch = sourceMaps.skip(i).take(_concurrency);
      final lists = await Future.wait(
        batch.map((map) => _fetchSource(map, limit)),
      );
      for (final list in lists) result.addAll(list);
    }

    // Each source is already capped at [limit] by _parseFeed; do NOT truncate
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
      // refresh. refreshMinutes == 0 means "every sync" (no throttle).
      if (!forceFetch && lastFetched > 0 && source.refreshMinutes > 0) {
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
        await _updateFetchMeta(source.id, DateTime.now(), etag, lastModified);
        return const <RSSItem>[];
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return const <RSSItem>[];
      }

      final doc = xml.XmlDocument.parse(_decode(response));
      final parsed = _parseFeed(doc, source, limit);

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

  List<RSSItem> _parseFeed(xml.XmlDocument doc, RSSSource source, int limit) {
    final root = doc.rootElement;
    final isAtom = root.name.local == "feed";
    final entries = _elements(root, isAtom ? ["entry"] : ["item"]).take(limit);

    final items = <RSSItem>[];
    for (final entry in entries) {
      final title = _textOf(entry, ["title"]) ?? "(untitled)";
      final link = isAtom
          ? _atomLink(entry)
          : (_textOf(entry, ["link"]) ?? _textOf(entry, ["guid"]));
      final guid = _textOf(entry, ["guid", "id"]) ?? link ?? title;
      final id = "${source.id}::$guid";

      String content = "";
      for (final name in ["encoded", "content", "description", "summary"]) {
        final v = _textOf(entry, [name]);
        if (v != null && v.trim().isNotEmpty) {
          content = v;
          break;
        }
      }
      final dom = html_parser.parse(content);
      final snippet = (dom.documentElement?.text ?? "").trim();

      final dateRaw = isAtom
          ? (_textOf(entry, ["published"]) ?? _textOf(entry, ["updated"]))
          : (_textOf(entry, ["pubDate", "date", "updated"]));
      final date = _parseDate(dateRaw);
      final creator = _textOf(entry, ["creator", "author", "name"]);

      final item = RSSItem(
        id: id,
        source: source.id,
        title: _stripCdata(title),
        link: link ?? "",
        date: date,
        content: content,
        snippet: snippet,
        creator: creator == null ? null : _stripCdata(creator),
        hasRead: false,
        starred: false,
      );

      // Reuse the DOM already parsed above instead of parsing the content a
      // second time just to find the thumbnail.
      final thumb = _attrOf(entry, ["url"], ["enclosure", "thumbnail", "content"]) ??
          _firstImageUrl(dom);
      if (thumb != null) item.thumb = thumb;
      items.add(item);
    }
    return items;
  }

  String? _atomLink(xml.XmlElement entry) {
    for (final l in _elements(entry, ["link"])) {
      final rel = l.getAttribute("rel");
      if (rel == null || rel == "alternate" || rel == "self") {
        final href = l.getAttribute("href");
        if (href != null && href.isNotEmpty) return href;
      }
    }
    return null;
  }

  Iterable<xml.XmlElement> _elements(xml.XmlNode node, List<String> names) {
    return node.descendants
        .whereType<xml.XmlElement>()
        .where((e) => names.contains(e.name.local));
  }

  xml.XmlElement? _first(xml.XmlNode node, List<String> names) {
    for (final e in node.descendants.whereType<xml.XmlElement>()) {
      if (names.contains(e.name.local)) return e;
    }
    return null;
  }

  String? _textOf(xml.XmlNode node, List<String> names) {
    final e = _first(node, names);
    if (e == null) return null;
    final t = e.text.trim();
    return t.isEmpty ? null : t;
  }

  String? _attrOf(
    xml.XmlNode node,
    List<String> attrs,
    List<String> elementNames,
  ) {
    for (final e in _elements(node, elementNames)) {
      for (final a in attrs) {
        final v = e.getAttribute(a);
        if (v != null && v.isNotEmpty && v.startsWith("http")) return v;
      }
    }
    return null;
  }

  String? _firstImageUrl(Document dom) {
    for (final img in dom.querySelectorAll("img")) {
      final src = img.attributes["src"];
      if (src != null && src.startsWith("http")) return src;
    }
    return null;
  }

  String _stripCdata(String s) {
    if (s.startsWith("<![CDATA[") && s.endsWith("]]>")) {
      return s.substring(9, s.length - 3).trim();
    }
    return s;
  }

  DateTime _parseDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return DateTime.now();
    final s = raw.trim();
    final iso = DateTime.tryParse(s);
    if (iso != null) return iso.toLocal();

    final rfc = RegExp(
      r"^\w{3},\s+(\d{1,2})\s+(\w{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})\s*(.*)$",
    ).firstMatch(s);
    if (rfc != null) {
      const months = {
        "Jan": 1, "Feb": 2, "Mar": 3, "Apr": 4, "May": 5, "Jun": 6,
        "Jul": 7, "Aug": 8, "Sep": 9, "Oct": 10, "Nov": 11, "Dec": 12,
      };
      final day = int.parse(rfc.group(1)!);
      final month = months[rfc.group(2)!] ?? 1;
      final year = int.parse(rfc.group(3)!);
      final hour = int.parse(rfc.group(4)!);
      final minute = int.parse(rfc.group(5)!);
      final second = int.parse(rfc.group(6)!);
      final zone = rfc.group(7)!.trim();
      // Build the wall-clock time as UTC, then apply the source timezone offset
      // and convert to the device's local zone. Using DateTime (local) here
      // would mislabel GMT feeds — e.g. 06:12 GMT shown as 06:12 local instead
      // of 14:12 Beijing time.
      final tz = RegExp(r"^([+-])(\d{2}):?(\d{2})$").firstMatch(zone);
      if (tz != null) {
        final sign = tz.group(1)! == "+" ? 1 : -1;
        final offset = Duration(
          hours: int.parse(tz.group(2)!) * sign,
          minutes: int.parse(tz.group(3)!) * sign,
        );
        return DateTime.utc(year, month, day, hour, minute, second)
            .subtract(offset)
            .toLocal();
      }
      // Named zones. IT之家 and RSSHub feeds publish pubDate in GMT (UTC).
      const namedOffsets = {
        "GMT": 0, "UTC": 0, "Z": 0, "UT": 0,
        "EST": -5, "EDT": -4, "CST": -6, "CDT": -5,
        "MST": -7, "MDT": -6, "PST": -8, "PDT": -7,
      };
      final named = namedOffsets[zone.toUpperCase()];
      if (named != null) {
        return DateTime.utc(year, month, day, hour, minute, second)
            .subtract(Duration(hours: named))
            .toLocal();
      }
      // Unknown zone name: fall back to treating the timestamp as UTC rather
      // than local, which is correct for the vast majority of RSS feeds.
      return DateTime.utc(year, month, day, hour, minute, second).toLocal();
    }
    return DateTime.now();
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
