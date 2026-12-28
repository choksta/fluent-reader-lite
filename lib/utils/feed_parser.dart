import 'package:fluent_reader_lite/models/item.dart';
import 'package:html/dom.dart' show Document;
import 'package:html/parser.dart' as html_parser;
import 'package:xml/xml.dart' as xml;

/// Pure RSS/Atom parsing, kept free of app state so it can run in a
/// background isolate (`Isolate.run`) during a sync without stalling the UI
/// thread while XML/HTML is parsed for every source.
List<RSSItem> parseFeed(String xmlText, String sourceId, int limit) {
  final root = xml.XmlDocument.parse(xmlText).rootElement;
  final isAtom = root.name.local == "feed";
  final entries = _elements(root, isAtom ? ["entry"] : ["item"]);

  final items = <RSSItem>[];
  for (final entry in entries) {
    final title = _textOf(entry, ["title"]) ?? "(untitled)";
    final link = isAtom
        ? _atomLink(entry)
        : (_textOf(entry, ["link"]) ?? _textOf(entry, ["guid"]));
    final guid = _textOf(entry, ["guid", "id"]) ?? link ?? title;
    final id = "$sourceId::$guid";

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
      source: sourceId,
      title: _stripCdata(title),
      link: link ?? "",
      // Undated entries use a stable epoch fallback instead of now(): a
      // fresh now() every fetch made them look newest and self-heal-loop.
      date: date ?? DateTime.fromMillisecondsSinceEpoch(0),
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
  // Sort before applying the limit: taking the first N document entries
  // dropped every new article on feeds that publish oldest-first.
  items.sort((a, b) => b.date.compareTo(a.date));
  return items.length > limit ? items.sublist(0, limit) : items;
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

/// First non-empty text of the first descendant matching [names].
/// Public: also used by `LocalServiceHandler.probeTitle`.
String? textOf(xml.XmlNode node, List<String> names) => _textOf(node, names);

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

DateTime? _parseDate(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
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
    // Strip RFC 822 comments like "+0800 (CST)" before matching the zone.
    final zone = rfc.group(7)!.replaceAll(RegExp(r"\s*\([^)]*\)"), "").trim();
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
  return null;
}
