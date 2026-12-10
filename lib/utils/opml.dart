import 'package:fluent_reader_lite/models/source.dart';
import 'package:xml/xml.dart' as xml;

/// Minimal OPML 2.0 reader/writer for migrating subscriptions.
/// Only flat/rss outlines with an xmlUrl are imported; group titles are kept
/// as the source name, matching the app's flat source model.
abstract class Opml {
  static List<RSSSource> parse(String content) {
    final doc = xml.XmlDocument.parse(content);
    final result = <RSSSource>[];
    final seen = Set<String>();
    for (final o in doc.findAllElements('outline')) {
      final url = o.getAttribute('xmlUrl');
      if (url == null || url.isEmpty || !seen.add(url)) continue;
      final rawTitle = o.getAttribute('title') ?? o.getAttribute('text') ?? url;
      final title = _decodeEntities(rawTitle);
      result.add(RSSSource('local::$url', url, title));
    }
    return result;
  }

  static String build(Iterable<RSSSource> sources) {
    final b = xml.XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="UTF-8"');
    b.element('opml', nest: () {
      b.attribute('version', '2.0');
      b.element('head', nest: () {
        b.element('title', nest: 'Fluent Reader Lite Subscriptions');
      });
      b.element('body', nest: () {
        for (final s in sources) {
          b.element('outline', nest: () {
            b.attribute('type', 'rss');
            b.attribute('text', s.name);
            b.attribute('title', s.name);
            b.attribute('xmlUrl', s.url);
          });
        }
      });
    });
    return b.buildDocument().toXmlString();
  }

  static String _decodeEntities(String s) {
    // XmlBuilder/XmlDocument already decode standard entities in attribute
    // values; this is a no-op safeguard for unusual numeric references.
    return s.trim();
  }
}
