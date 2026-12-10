enum SourceOpenTarget { Local, FullContent, Webpage, External }

class RSSSource {
  String id;
  String url;
  String? iconUrl;
  String name;
  SourceOpenTarget openTarget = SourceOpenTarget.Local;
  bool hidden = false;
  int unreadCount = 0;
  DateTime latest = DateTime.now();
  String lastTitle = "";

  // HTTP cache metadata for local RSS fetching. Kept in the model so ordinary
  // source edits (rename/icon/openTarget) never wipe them via replace inserts.
  int lastFetched = 0;
  String? etag;
  String? lastModified;
  /// Per-source fetch interval in minutes (0 = every sync).
  int refreshMinutes = 15;

  RSSSource(this.id, this.url, this.name);

  RSSSource._privateConstructor(
    this.id,
    this.url,
    this.iconUrl,
    this.name,
    this.openTarget,
    this.hidden,
    this.unreadCount,
    this.latest,
    this.lastTitle,
    this.lastFetched,
    this.etag,
    this.lastModified,
    this.refreshMinutes,
  );

  RSSSource clone() {
    return RSSSource._privateConstructor(
      this.id,
      this.url,
      this.iconUrl,
      this.name,
      this.openTarget,
      this.hidden,
      this.unreadCount,
      this.latest,
      this.lastTitle,
      this.lastFetched,
      this.etag,
      this.lastModified,
      this.refreshMinutes,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      "sid": id,
      "url": url,
      "iconUrl": iconUrl,
      "name": name,
      "openTarget": openTarget.index,
      "hidden": hidden ? 1 : 0,
      "latest": latest.millisecondsSinceEpoch,
      "lastTitle": lastTitle,
      "lastFetched": lastFetched,
      "etag": etag,
      "lastModified": lastModified,
      "refreshMinutes": refreshMinutes,
    };
  }

  factory RSSSource.fromMap(Map<String, dynamic> map) {
    return RSSSource._privateConstructor(
      map["sid"],
      map["url"],
      map["iconUrl"],
      map["name"],
      SourceOpenTarget.values[map["openTarget"]],
      map["hidden"] == 1,
      0, // Default unreadCount
      DateTime.fromMillisecondsSinceEpoch(map["latest"]),
      // Older schemas declared lastTitle INTEGER; guard against a numeric value
      // arriving here and crashing the String field.
      map["lastTitle"]?.toString() ?? "",
      map["lastFetched"] ?? 0,
      map["etag"],
      map["lastModified"],
      map["refreshMinutes"] ?? 15,
    );
  }
}
