import 'package:fluent_reader_lite/utils/utils.dart';

class RSSItem {
  String id;
  String source;
  String title;
  String link;
  DateTime date;
  String content;
  String snippet;
  bool hasRead;
  bool starred;
  String? creator; // Optional
  String? thumb; // Optional

  String? _contentText; // Lazily computed plain text for full-text search.

  /// Visible prose with HTML tags/entities stripped. Search matches this,
  /// not the raw HTML (where "p"/"class" would match nearly every item).
  String get contentText => _contentText ??= Utils.plainText(content);

  RSSItem(
      {required this.id,
      required this.source,
      required this.title,
      required this.link,
      required this.date,
      required this.content,
      required this.snippet,
      required this.hasRead,
      required this.starred,
      this.creator,
      this.thumb});

  RSSItem clone() {
    final copy = RSSItem(
      id: id,
      source: source,
      title: title,
      link: link,
      date: date,
      content: content,
      snippet: snippet,
      hasRead: hasRead,
      starred: starred,
      creator: creator,
      thumb: thumb,
    );
    // updateItem() clones on every read/star toggle; dropping the stripped
    // text made the next contentText access re-strip the whole HTML body.
    copy._contentText = _contentText;
    return copy;
  }

  Map<String, dynamic> toMap() {
    return {
      "iid": id,
      "source": source,
      "title": title,
      "link": link,
      "date": date.millisecondsSinceEpoch,
      "content": content,
      "contentText": contentText,
      "snippet": snippet,
      "hasRead": hasRead? 1 : 0,
      "starred": starred? 1 : 0,
      "creator": creator,
      "thumb": thumb,
    };
  }

  factory RSSItem.fromMap(Map<String, dynamic> map) {
    final item = RSSItem(
      id: map["iid"],
      source: map["source"],
      title: map["title"],
      link: map["link"],
      date: DateTime.fromMillisecondsSinceEpoch(map["date"]),
      content: map["content"],
      snippet: map["snippet"],
      hasRead: map["hasRead"] != 0,
      starred: map["starred"] != 0,
      creator: map["creator"],
      thumb: map["thumb"],
    );
    // Prefer the persisted plain text (already stripped during backfill or
    // insert); fall back to computing it for rows from older schema.
    final stored = map["contentText"] as String?;
    if (stored != null && stored.isNotEmpty) item._contentText = stored;
    return item;
  }
}
